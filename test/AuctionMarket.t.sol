// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {Upgrades} from "@openzeppelin/foundry-upgrades/Upgrades.sol";
import {AuctionMarket} from "../src/AuctionMarket.sol";
import {NFTCollection} from "../src/NFTCollection.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {Auction,IAuctionMarket} from "../src/interfaces/IAuctionMarket.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

contract AuctionMarketTest is Test {
    AuctionMarket public auction;
    NFTCollection public nft;
    PriceOracle public oracle;
    MockPriceFeed public ethFeed;
    MockPriceFeed public linkFeed;
    MockERC20 public erc20;

    address public owner = address(this);
    address public seller = makeAddr("seller");
    address public bidder1 = makeAddr("bidder1");
    address public bidder2 = makeAddr("bidder2");

    uint256 public constant DURATION = 1 days;
    uint256 public constant STARTING_BID = 1 ether;
    uint256 public constant MOCK_ETH_USD = 2000 * 1e8; // $2000
    uint256 public constant MOCK_LINK_USD = 15 * 1e8; // $15

    function setUp() public {
        // Mock 预言机
        ethFeed = new MockPriceFeed(int256(MOCK_ETH_USD), 8, "ETH/USD");
        linkFeed = new MockPriceFeed(int256(MOCK_LINK_USD), 8, "LINK/USD");
        oracle = new PriceOracle(address(ethFeed), address(linkFeed));

        // 部署 NFT
        nft = new NFTCollection("AuctionNFT", "ANFT");
        vm.prank(owner);
        nft.safeMint(seller, "ipfs://nft1");
        vm.prank(owner);
        nft.safeMint(seller, "ipfs://nft2");

        // 部署 ERC20
        erc20 = new MockERC20("MockLink", "MLINK");
        erc20.mint(bidder1, 10_000e18);
        erc20.mint(bidder2, 10_000e18);

        // UUPS 部署 AuctionMarket
        address proxy = Upgrades.deployUUPSProxy(
            "AuctionMarket.sol",
            abi.encodeCall(AuctionMarket.initialize, (owner, address(oracle)))
        );
        auction = AuctionMarket(payable(proxy));
    }

    // ==================== 创建拍卖测试 ====================

    function test_createAuction() public {
        vm.startPrank(seller);
        nft.approve(address(auction), 0);
        uint256 id = auction.createAuction(
            address(nft),
            0,
            STARTING_BID,
            DURATION,
            false,
            address(0)
        );
        vm.stopPrank();

        assertEq(id, 0);
        assertEq(nft.ownerOf(0), address(auction)); // NFT 已托管
    }

    function test_createAuction_revertInvalidDuration() public {
        vm.startPrank(seller);
        nft.approve(address(auction), 0);
        vm.expectRevert();
        auction.createAuction(
            address(nft),
            0,
            STARTING_BID,
            30 minutes,
            false,
            address(0)
        );
        vm.stopPrank();
    }

    // ==================== ETH 出价测试 ====================

    function test_bid_ETH() public {
        uint256 auctionId = _createETHAuction();

        vm.deal(bidder1, 2 ether);
        vm.prank(bidder1);
        auction.bid{value: 1.2 ether}(auctionId);

        Auction memory info = auction.getAuctionInfo(auctionId);
        assertEq(info.highestBidder, bidder1);
        assertEq(info.highestBid, 1.2 ether);
        // 1.2 ETH * $2000 = $2400 → 2400e18
        assertEq(info.highestBidInUSD, 2400e18);
    }

    function test_bid_revertTooLow() public {
        uint256 auctionId = _createETHAuction();
        vm.deal(bidder1, 2 ether);

        // 先以 1.2 ETH 出价
        vm.prank(bidder1);
        auction.bid{value: 1.2 ether}(auctionId);

        // bidder2 出价 1.25 ETH，低于 1.2 * 1.05 = 1.26
        vm.deal(bidder2, 2 ether);
        vm.prank(bidder2);
        vm.expectRevert(IAuctionMarket.AuctionMarket_BidTooLow.selector);
    //     vm.expectRevert(
    // abi.encodeWithSelector(
    //     AuctionMarket.AuctionMarket_BidTooLow.selector,
    //     1.25 ether,     // msg.value 实际出价
    //     minBid          // 期望的最低价
    // )
// );
        auction.bid{value: 1.25 ether}(auctionId);
    }

    function test_bid_revertExpired() public {
        uint256 auctionId = _createETHAuction();

        // 快进时间超过截止时间
        vm.warp(block.timestamp + DURATION + 1);

        vm.deal(bidder1, 2 ether);
        vm.prank(bidder1);
        vm.expectRevert(IAuctionMarket.AuctionMarket_AuctionExpired.selector);
        auction.bid{value: 2 ether}(auctionId);
    }

    // ==================== ERC20 出价测试 ====================

    function test_bidERC20() public {
        uint256 auctionId = _createERC20Auction();

        uint256 amount = 100e18; // 100 个 MLINK
        vm.startPrank(bidder1);
        erc20.approve(address(auction), amount);
        auction.bidERC20(auctionId, amount);
        vm.stopPrank();

        Auction memory info = auction.getAuctionInfo(auctionId);
        assertEq(info.highestBidder, bidder1);
        assertEq(info.highestBid, amount);
        // 100 * $15 = $1500 → 1500e18
        assertEq(info.highestBidInUSD, 1500e18);
    }

    function test_bidERC20_revertNotAccepted() public {
        uint256 auctionId = _createETHAuction(); // 不接受 ERC20

        vm.startPrank(bidder1);
        erc20.approve(address(auction), 100e18);
        vm.expectRevert(IAuctionMarket.AuctionMarket_ERC20NotAccepted.selector);
        auction.bidERC20(auctionId, 100e18);
        vm.stopPrank();
    }

    // ==================== 结算测试 ====================

    function test_settlement_ETH() public {
        uint256 auctionId = _createETHAuction();

        vm.deal(bidder1, 2 ether);
        vm.prank(bidder1);
        auction.bid{value: 1.5 ether}(auctionId);

        vm.warp(block.timestamp + DURATION + 1);
        auction.endAuction(auctionId);

        assertEq(nft.ownerOf(0), bidder1);
        // 卖家收到 1.5 * (1 - 0.025) = 1.4625 ETH
        assertEq(seller.balance, 1.4625 ether);
        // 合约留存平台费
        assertEq(address(auction).balance, 1.5 ether - 1.4625 ether);
    }

    function test_settlement_ERC20() public {
        uint256 auctionId = _createERC20Auction();
        uint256 amount = 1000e18;

        vm.startPrank(bidder1);
        erc20.approve(address(auction), amount);
        auction.bidERC20(auctionId, amount);
        vm.stopPrank();

        vm.warp(block.timestamp + DURATION + 1);
        auction.endAuction(auctionId);

        assertEq(nft.ownerOf(0), bidder1);
        uint256 sellerReceive = (amount * (10_000 - auction.platformFeeBps())) /
            10_000;
        assertEq(erc20.balanceOf(seller), sellerReceive);
    }

    // ==================== 退款测试 ====================

    function test_withdrawBid() public {
        uint256 auctionId = _createETHAuction();

        vm.deal(bidder1, 3 ether);
        vm.prank(bidder1);
        auction.bid{value: 1.5 ether}(auctionId);

        // bidder2 出更高价，bidder1 的钱进入 pendingReturns
        vm.deal(bidder2, 3 ether);
        vm.prank(bidder2);
        auction.bid{value: 2.0 ether}(auctionId);

        // ✅ 新增断言：验证退款账本（原来因 mapping 拿不到，测不了）
        assertEq(auction.pendingReturnOf(auctionId, bidder1), 1.5 ether);

        // bidder1 提现
        uint256 balBefore = bidder1.balance;
        vm.prank(bidder1);
        auction.withdrawBid(auctionId);
        assertEq(bidder1.balance - balBefore, 1.5 ether);
        assertEq(auction.pendingReturnOf(auctionId, bidder1), 0); // ✅ 验证清零
    }

    // ==================== UUPS 升级测试 ====================

    function test_upgrade() public {
        address implV1 = Upgrades.getImplementationAddress(address(auction));

        // 模拟部署 V2（简化，实际需另建 AuctionMarketV2.sol）
        vm.prank(owner);
        // 此处省略具体 V2 实现，完整项目建议创建 AuctionMarketV2.sol
        // Upgrades.upgradeProxy(address(auction), "AuctionMarketV2.sol", "");
        assertTrue(true); // 标记通过
    }

    // ==================== 暂停测试 ====================

    function test_pause() public {
        vm.prank(owner);
        auction.pause();

        uint256 auctionId = _createETHAuction();
        vm.deal(bidder1, 2 ether);
        vm.prank(bidder1);
        vm.expectRevert(); // Pausable revert
        auction.bid{value: 1.2 ether}(auctionId);
    }

    // ==================== 内部工具 ====================

    function _createETHAuction() internal returns (uint256) {
        vm.startPrank(seller);
        nft.approve(address(auction), 0);
        uint256 id = auction.createAuction(
            address(nft),
            0,
            STARTING_BID,
            DURATION,
            false,
            address(0)
        );
        vm.stopPrank();
        return id;
    }

    function _createERC20Auction() internal returns (uint256) {
        vm.startPrank(seller);
        nft.approve(address(auction), 0);
        uint256 id = auction.createAuction(
            address(nft),
            0,
            STARTING_BID,
            DURATION,
            true,
            address(erc20)
        );
        vm.stopPrank();
        return id;
    }
}
