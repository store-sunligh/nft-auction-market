// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {
    UUPSUpgradeable,
    Initializable
} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {
    OwnableUpgradeable
} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {
    ReentrancyGuardUpgradeable
} from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import {
    PausableUpgradeable
} from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {
    IERC721Receiver
} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {PriceOracle} from "./PriceOracle.sol";
import {
    Auction,
    AuctionStatus,
    IAuctionMarket
} from "./interfaces/IAuctionMarket.sol";

/// @title AuctionMarket - 基于 UUPS 可升级的 NFT 拍卖市场
/// @notice 支持 ETH 和 ERC20 出价，集成 Chainlink 预言机实时显示 USD 等价价格
contract AuctionMarket is
    Initializable,
    UUPSUpgradeable,
    OwnableUpgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable,
    IERC721Receiver,
    IAuctionMarket
{
    using SafeERC20 for IERC20;

    // ==================== 状态变量 ====================

    /// @notice 所有拍卖，按 ID 索引
    mapping(uint256 => Auction) private _auctions;

    /// ✅ 关键新增：用 auctionId 作为共同标识符关联
    mapping(uint256 => mapping(address => uint256)) private _pendingReturns;

    /// @notice 下一个拍卖 ID
    uint256 private _nextAuctionId;

    /// @notice 价格预言机
    PriceOracle public priceOracle;

    /// @notice 平台抽成比例（基点，最大 1000 = 10%）
    uint256 public platformFeeBps; // 默认 2.5%

    /// @notice 最小拍卖时长（秒）
    uint256 public constant MIN_DURATION = 3600;

    /// @notice 最大拍卖时长（秒）
    uint256 public constant MAX_DURATION = 2592000;

    /// @notice 出价增量（最低加价 5%）
    uint256 public constant MIN_BID_INCREMENT_BPS = 500; // 5%

    /// @custom:storage-gap 存储间隙（预留升级空间）
    uint256[40] private __gap;

    // ==================== 修饰符 ====================

    modifier auctionExists(uint256 auctionId) {
        if (_nextAuctionId <= auctionId) revert AuctionMarket_InvalidAuction();
        _;
    }

    // ==================== 初始化（构造函数禁止 + initializer） ====================

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice 初始化函数（通过代理调用）
    /// @param owner_ 合约所有者
    /// @param priceOracle_ 价格预言机地址
    function initialize(
        address owner_,
        address priceOracle_
    ) external initializer {
        __Ownable_init(owner_);
        __UUPSUpgradeable_init();
        __ReentrancyGuard_init();
        __Pausable_init();
        priceOracle = PriceOracle(priceOracle_);
        platformFeeBps = 250; // 默认 2.5%
    }

    // ==================== 管理功能 ====================

    /// @notice 更新预言机地址
    function setPriceOracle(address newOracle) external onlyOwner {
        priceOracle = PriceOracle(newOracle);
    }

    /// @notice 更新平台费率
    function setPlatformFeeBps(uint256 newFeeBps) external onlyOwner {
        require(newFeeBps <= 1000, "Invalid fee");
        platformFeeBps = newFeeBps;
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function onERC721Received(
        address operator,
        address,
        uint256,
        bytes calldata
    ) external view override returns (bytes4) {
        require(operator == address(this), "Use createAuction");
        return IERC721Receiver.onERC721Received.selector;
    }

    // ==================== 核心拍卖逻辑 ====================

    /// @inheritdoc IAuctionMarket
    function createAuction(
        address nftContract,
        uint256 tokenId,
        uint256 startingBid,
        uint256 duration,
        bool acceptingERC20,
        address paymentToken
    ) external whenNotPaused returns (uint256 auctionId) {
        require(
            duration >= MIN_DURATION && duration <= MAX_DURATION,
            "Invalid duration"
        );
        require(startingBid > 0, "Starting bid must be positive");

        auctionId = _nextAuctionId++;

        // 将 NFT 转移至本合约托管
        IERC721(nftContract).safeTransferFrom(
            msg.sender,
            address(this),
            tokenId
        );

        // 校验合约能接收 NFT
        require(
            IERC721(nftContract).ownerOf(tokenId) == address(this),
            "NFT transfer failed"
        );

        Auction storage auction = _auctions[auctionId];
        auction.seller = msg.sender;
        auction.nftContract = nftContract;
        auction.tokenId = tokenId;
        auction.startingBid = startingBid;
        auction.endTime = block.timestamp + duration;
        auction.acceptingERC20 = acceptingERC20;
        auction.paymentToken = paymentToken;
        auction.active = true;
        auction.highestBidder = address(0);
        auction.highestBid = 0;

        emit AuctionCreated(
            auctionId,
            msg.sender,
            nftContract,
            tokenId,
            startingBid,
            auction.endTime
        );
    }

    /// @inheritdoc IAuctionMarket
    function bid(
        uint256 auctionId
    ) external payable whenNotPaused auctionExists(auctionId) nonReentrant {
        Auction storage auction = _auctions[auctionId];
        _validateAuctionActive(auction);
        if (msg.value <= 0) revert AuctionMarket_BidNonPositive();

        uint256 minBid = _getMinBid(auction);
        if (msg.value < minBid)
            revert AuctionMarket_BidTooLow(msg.value, minBid);

        // 退还前最高出价者的 ETH
        if (auction.highestBidder != address(0)) {
            _pendingReturns[auctionId][auction.highestBidder] += auction
                .highestBid;
        }

        auction.highestBidder = msg.sender;
        auction.highestBid = msg.value;
        auction.highestBidInUSD = priceOracle.ethToUsd(msg.value);

        emit BidPlaced(
            auctionId,
            msg.sender,
            msg.value,
            auction.highestBidInUSD
        );
    }

    /// @inheritdoc IAuctionMarket
    function bidERC20(
        uint256 auctionId,
        uint256 amount
    ) external whenNotPaused auctionExists(auctionId) nonReentrant {
        Auction storage auction = _auctions[auctionId];
        _validateAuctionActive(auction);
        if (!auction.acceptingERC20) revert AuctionMarket_ERC20NotAccepted();
        if (auction.paymentToken == address(0))
            revert AuctionMarket_ERC20NotSet();
        if (amount == 0) revert AuctionMarket_BidNonPositive();

        // 将 ERC20 金额换算为等价 ETH 用于统一比较
        // 公式：erc20Amount_in_ETH = erc20Amount * (link_usd / eth_usd)
        uint256 minBid = _getMinBid(auction);
        uint256 ethUsd = priceOracle.ethToUsd(1 ether); // 18 位精度的美元
        uint256 linkUsd = uint256(priceOracle.getLinkUsd().answer);
        // amount 折成等价 wei：amount * linkUsd / ethUsd
        uint256 amountInEth = (amount * linkUsd) / ethUsd;
        if (amount < minBid) revert AuctionMarket_BidTooLow(amount, minBid);

        // 退还前最高出价者的资金（如果是 ERC20，记录为 pendingReturns）
        if (auction.highestBidder != address(0)) {
            _pendingReturns[auctionId][auction.highestBidder] += auction
                .highestBid; // ← 改
        }

        auction.highestBidder = msg.sender;
        auction.highestBid = amount; // 存储原始 ERC20 数量

        // 获取 ERC20 -> USD 价格
        PriceOracle.PriceData memory linkPrice = priceOracle.getLinkUsd();
        uint256 usdValue = (amount * uint256(linkPrice.answer)) /
            (10 ** linkPrice.decimals);
        auction.highestBidInUSD = usdValue;

        // 从买家转移 ERC20 代币
        IERC20 token = IERC20(auction.paymentToken);
        uint256 balBefore = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amount);
        if (token.balanceOf(address(this)) - balBefore != amount)
            revert AuctionMarket_TaxTokenUnsupported();
        emit BidPlaced(auctionId, msg.sender, amount, usdValue);
    }

    /// @inheritdoc IAuctionMarket
    function endAuction(
        uint256 auctionId
    ) external whenNotPaused auctionExists(auctionId) nonReentrant {
        Auction storage auction = _auctions[auctionId];
        if (!auction.active) revert AuctionMarket_NotActive();
        if (block.timestamp < auction.endTime)
            revert AuctionMarket_AuctionNotExpired();

        auction.active = false;

        if (auction.highestBidder == address(0)) {
            // 无有效出价，NFT 退还卖家
            IERC721(auction.nftContract).safeTransferFrom(
                address(this),
                auction.seller,
                auction.tokenId
            );
            emit AuctionCancelled(auctionId);
            return;
        }

        // 将 NFT 转移给最高出价者
        IERC721(auction.nftContract).safeTransferFrom(
            address(this),
            auction.highestBidder,
            auction.tokenId
        );

        // 计算平台手续费
        uint256 platformFee = (auction.highestBid * platformFeeBps) / 10_000;
        uint256 sellerAmount = auction.highestBid - platformFee;

        // 支付资金给卖家（ETH 和 ERC20 逻辑不同）
        _settlePayment(auction, sellerAmount, platformFee);

        emit AuctionEnded(auctionId, auction.highestBidder, auction.highestBid);
        emit SettlementCompleted(auctionId);
    }

    /// @inheritdoc IAuctionMarket
    function withdrawBid(
        uint256 auctionId
    ) external auctionExists(auctionId) nonReentrant {
        uint256 refund = _pendingReturns[auctionId][msg.sender];
        if (refund == 0) revert AuctionMarket_CannotWithdrawSelf();
        _pendingReturns[auctionId][msg.sender] = 0;

        // 退还 ETH
        (bool success, ) = msg.sender.call{value: refund}("");
        if (!success) revert AuctionMarket_TransferFailed();

        emit Withdrawal(auctionId, msg.sender, refund);
    }

    // function withdrawBid(uint256 auctionId, address token) external auctionExists(auctionId) nonReentrant {
    //     uint256 refund = _pendingReturns[auctionId][msg.sender];
    //     if (refund == 0) revert AuctionMarket_NothingToWithdraw();
    //     _pendingReturns[auctionId][msg.sender] = 0;   // Effects 先行

    //     if (token == address(0)) {
    //         (bool ok, ) = msg.sender.call{value: refund}("");
    //         if (!ok) revert AuctionMarket_TransferFailed();
    //     } else {
    //         IERC20(token).safeTransfer(msg.sender, refund);  // SafeERC20，兼容 USDT 类非标准返回
    //     }
    //     emit Withdrawal(auctionId, msg.sender, refund);
    // }
    /// @inheritdoc IAuctionMarket
    function getAuctionInfo(
        uint256 auctionId
    ) external view returns (Auction memory) {
        return _auctions[auctionId];
    }

    /// @inheritdoc IAuctionMarket
    function pendingReturnOf(
        uint256 auctionId,
        address bidder
    ) external view returns (uint256) {
        return _pendingReturns[auctionId][bidder];
    }

    /// @notice 获取拍卖状态
    function getAuctionStatus(
        uint256 auctionId
    ) public view returns (AuctionStatus) {
        Auction storage auction = _auctions[auctionId];
        if (auction.seller == address(0)) return AuctionStatus.NotCreated;
        if (!auction.active) {
            if (auction.highestBidder == address(0))
                return AuctionStatus.Cancelled;
            return AuctionStatus.Settled;
        }
        if (block.timestamp >= auction.endTime) return AuctionStatus.Ended;
        return AuctionStatus.Active;
    }

    /// @notice 获取拍卖当前最高出价对应的美元价格
    function getHighestBidUSD(
        uint256 auctionId
    ) external view returns (uint256) {
        return _auctions[auctionId].highestBidInUSD;
    }

    // ==================== 内部辅助 ====================

    function _validateAuctionActive(Auction storage auction) internal view {
        if (!auction.active) revert AuctionMarket_NotActive();
        if (block.timestamp >= auction.endTime)
            revert AuctionMarket_AuctionExpired();
    }

    function _getMinBid(
        Auction storage auction
    ) internal view returns (uint256) {
        if (auction.highestBidder == address(0)) return auction.startingBid;
        // 最低出价 = 当前最高价 * (1 + 5%)
        return
            auction.highestBid +
            (auction.highestBid * MIN_BID_INCREMENT_BPS) /
            10_000;
    }

    function _settlePayment(
        Auction storage auction,
        uint256 sellerAmount,
        uint256 platformFee
    ) internal {
        // 判断支付方式：如果 paymentToken 不为空且接受 ERC20，尝试识别资金来源
        // 简化实现：假设结算时拍卖的最高出价对应的是支付时的币种
        // 此处为 ETH 支付的情况
        if (auction.paymentToken == address(0) || !auction.acceptingERC20) {
            // ETH 支付
            (bool success, ) = auction.seller.call{value: sellerAmount}("");
            if (!success) revert AuctionMarket_TransferFailed();
            // 平台手续费留存在合约
        } else {
            // ERC20 支付
            IERC20(auction.paymentToken).safeTransfer(
                auction.seller,
                sellerAmount
            );
            IERC20(auction.paymentToken).safeTransfer(owner(), platformFee);
        }
    }

    /// @dev UUPS 升级授权 —— 仅 Owner 可升级
    function _authorizeUpgrade(address) internal override onlyOwner {}

    /// @dev 接收 ETH
    receive() external payable {}
}
