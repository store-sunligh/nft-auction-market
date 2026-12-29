// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Upgrades} from "@openzeppelin/foundry-upgrades/Upgrades.sol";
import {NFTCollection} from "../src/NFTCollection.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {AuctionMarket} from "../src/AuctionMarket.sol";
import {StdUtils} from "forge-std/StdUtils.sol";

contract DeployScript is Script {
    // Sepolia Chainlink 地址（已核验）
    // address constant ETH_USD_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    // address constant LINK_USD_FEED = 0xc59E3633BAAC79493d908e63626716e204A45EdF; // BTC/USD Sepolia，需替换实际 LINK/USD
    // ⚠️ 注意：LINK/USD Sepolia 地址请以 Chainlink 官方文档为准
    // 参考: https://docs.chain.link/data-feeds/price-feeds/addresses/?network=sepolia

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address ETH_USD_FEED = vm.envAddress("ETH_USD_FEED");
        address LINK_USD_FEED = vm.envAddress("LINK_USD_FEED");
        vm.startBroadcast(pk);

        // 1. 部署 PriceOracle
        PriceOracle oracle = new PriceOracle(ETH_USD_FEED, LINK_USD_FEED);
        console2.log("PriceOracle deployed at:", address(oracle));

        // 2. 部署 NFT Collection
        NFTCollection nft = new NFTCollection("AuctionNFT", "ANFT");
        console2.log("NFTCollection deployed at:", address(nft));

        // 3. UUPS 部署 AuctionMarket
        address auctionProxy = Upgrades.deployUUPSProxy(
            "AuctionMarket.sol",
            abi.encodeCall(
                AuctionMarket.initialize,
                (vm.addr(pk), address(oracle))
            )
        );
        console2.log("AuctionMarket proxy at:", auctionProxy);

        vm.stopBroadcast();
    }
}
