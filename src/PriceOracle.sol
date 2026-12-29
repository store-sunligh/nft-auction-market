// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/// @title PriceOracle - 封装 Chainlink Data Feeds，提供 USD 价格查询
/// @notice 使用 ETH/USD 和 LINK/USD 两个喂价源
contract PriceOracle {
    // Chainlink Sepolia 地址（已通过文档核验）
    AggregatorV3Interface public immutable ethUsdFeed;
    AggregatorV3Interface public immutable linkUsdFeed;

    /// @notice ETH/USD 精度：8 位小数
    /// @notice LINK/USD 精度：8 位小数
    error PriceOracle_StalePrice();
    error PriceOracle_InvalidAnswer();

    /// @notice 价格最大允许过期时间（秒）
    uint256 public constant MAX_STALENESS = 3600; // 1 小时

    struct PriceData {
        int256 answer;     // 原始价格值
        uint80 roundId;    // 轮次 ID
        uint256 updatedAt; // 更新时间戳
        uint8 decimals;    // 小数位数
    }

    constructor(address ethUsdFeed_, address linkUsdFeed_) {
        ethUsdFeed = AggregatorV3Interface(ethUsdFeed_);
        linkUsdFeed = AggregatorV3Interface(linkUsdFeed_);
    }

    /// @notice 获取 ETH/USD 最新价格数据
    function getEthUsd() public view returns (PriceData memory) {
        return _getLatestRoundData(ethUsdFeed);
    }

    /// @notice 获取 LINK/USD 最新价格数据
    function getLinkUsd() public view returns (PriceData memory) {
        return _getLatestRoundData(linkUsdFeed);
    }

    /// @notice 将 ETH 金额转换为 USD（返回精度 1e18 的定点数）
    function ethToUsd(uint256 ethAmount) external view returns (uint256) {
        PriceData memory price = _getLatestRoundData(ethUsdFeed);
        // ethAmount(1e18) * price(1e8) / 1e8 = ethAmount 在 USD 下 1e18 精度
        return (ethAmount * uint256(price.answer)) / (10 ** price.decimals);
    }

    /// @notice 将 ERC20(LINK) 金额转换为 USD（返回精度 1e18 的定点数）
    function linkToUsd(uint256 linkAmount) external view returns (uint256) {
        PriceData memory price = _getLatestRoundData(linkUsdFeed);
        // linkAmount 假设 18 位小数（与 LINK 一致）
        return (linkAmount * uint256(price.answer)) / (10 ** price.decimals);
    }

    /// @notice 通用函数：查询任意 feed 的最新价格
    function getFeedLatest(AggregatorV3Interface feed) external view returns (PriceData memory) {
        return _getLatestRoundData(feed);
    }

    /// @dev 内部获取并验证价格
    function _getLatestRoundData(AggregatorV3Interface feed) internal view returns (PriceData memory) {
        (
            uint80 roundId,
            int256 answer,
            , // startedAt
            uint256 updatedAt,
            uint80 answeredInRound
        ) = feed.latestRoundData();

        if (answeredInRound < roundId) revert PriceOracle_StalePrice();
        if (block.timestamp - updatedAt > MAX_STALENESS) revert PriceOracle_StalePrice();
        if (answer <= 0) revert PriceOracle_InvalidAnswer();

        uint8 dec = feed.decimals();

        return PriceData({answer: answer, roundId: roundId, updatedAt: updatedAt, decimals: dec});
    }
}