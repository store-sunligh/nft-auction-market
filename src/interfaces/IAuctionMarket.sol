// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice 拍卖状态枚举
enum AuctionStatus {
    NotCreated, // 不存在
    Active, // 进行中
    Ended, // 已结束（有有效出价）
    Cancelled, // 已取消
    Settled // 已结算
}

/// @notice 拍卖数据结构
struct Auction {
    address seller; // 卖家
    address nftContract; // NFT 合约地址
    uint256 tokenId; // NFT Token ID
    uint256 startingBid; // 起拍价（wei）
    uint256 endTime; // 截止时间戳
    bool acceptingERC20; // 是否接受 ERC20
    address paymentToken; // ERC20 代币地址（若接受 ERC20）
    address highestBidder; // 最高出价者
    uint256 highestBid; // 最高出价（wei）
    uint256 highestBidInUSD; // 最高出价对应的美元价（精度 1e18）
    bool active; // 是否处于活跃状态
}

interface IAuctionMarket {
    // --- 事件 ---
    event AuctionCreated(
        uint256 indexed auctionId,
        address indexed seller,
        address indexed nftContract,
        uint256 tokenId,
        uint256 startingBid,
        uint256 endTime
    );
    event BidPlaced(
        uint256 indexed auctionId,
        address indexed bidder,
        uint256 amount,
        uint256 usdEquivalent
    );
    event AuctionEnded(
        uint256 indexed auctionId,
        address indexed winner,
        uint256 winningBid
    );
    event AuctionCancelled(uint256 indexed auctionId);
    event Withdrawal(
        uint256 indexed auctionId,
        address indexed bidder,
        uint256 amount
    );
    event SettlementCompleted(uint256 indexed auctionId);

    // --- 错误 ---
    // ============================================================
    // ✅ 移到文件顶层：全局可见，AuctionMarket / IAuctionMarket / 测试
    //    三处都能直接用裸名字或 ContractName. 前缀引用
    // ============================================================
    error AuctionMarket_NotFound(uint256 auctionId);
    error AuctionMarket_NotOwner(address caller);
    error AuctionMarket_BidTooLow(uint256 bid, uint256 minBid);
    error AuctionMarket_AuctionEnded(uint256 auctionId);
    error AuctionMarket_AuctionNotEnded(uint256 auctionId);
    error AuctionMarket_InvalidDuration(uint256 duration);
    error AuctionMarket_InvalidStartingBid(uint256 startingBid);
    error AuctionMarket_TransferFailed();
    error AuctionMarket_PaymentFailed();
    error AuctionMarket_CannotWithdrawSelf();
    error AuctionMarket_NoPaymentToken();
    error AuctionMarket_InsufficientBalance(
        uint256 available,
        uint256 required
    );
    error AuctionMarket_ERC20TransferFailed();
    error AuctionMarket_Paused();
    error AuctionMarket_UpgradeToZeroAddress();
    error AuctionMarket_InvalidAuction();
    error AuctionMarket_NotSeller(address caller);
    error AuctionMarket_NotActive();
    error AuctionMarket_AuctionExpired();
    error AuctionMarket_AuctionNotExpired();
    error AuctionMarket_BidNonPositive();
    error AuctionMarket_ERC20NotAccepted();
    error AuctionMarket_ERC20NotSet();
    error AuctionMarket_TaxTokenUnsupported();
    function createAuction(
        address nftContract,
        uint256 tokenId,
        uint256 startingBid,
        uint256 duration,
        bool acceptingERC20,
        address paymentToken
    ) external returns (uint256 auctionId);

    function bid(uint256 auctionId) external payable;

    function bidERC20(uint256 auctionId, uint256 amount) external;

    function endAuction(uint256 auctionId) external;

    function withdrawBid(uint256 auctionId) external;

    function getAuctionInfo(
        uint256 auctionId
    ) external view returns (Auction memory);

    function pendingReturnOf(
        uint256 auctionId,
        address bidder
    ) external view returns (uint256);
}
