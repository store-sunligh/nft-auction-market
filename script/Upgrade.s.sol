// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Upgrades} from "@openzeppelin/foundry-upgrades/Upgrades.sol";

contract UpgradeScript is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");

        // 从配置读取已部署代理地址
        address auctionProxy = vm.envAddress("AUCTION_PROXY");

        vm.startBroadcast(pk);

        Upgrades.upgradeProxy(
            auctionProxy,
            "AuctionMarket.sol:AuctionMarketV2",  // V2 合约名称
            ""  // 如需调用 V2 初始化函数，填入 calldata
        );

        console2.log("Upgrade complete, proxy:", auctionProxy);

        vm.stopBroadcast();
    }
}