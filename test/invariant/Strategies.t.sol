// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";
import "test/invariant/StrategiesTestHandler.sol";

import {StdInvariant} from "forge-std/StdInvariant.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

struct StrategyParams {
    CalculationsInitParams params;
    uint256 swapFee;
    uint256 rewarderFee;
    uint256 burntAtSwap;
}

contract StrategiesTest is Test {
    // Balanced strategy
    StrategyParams s1 =
        StrategyParams(CalculationsInitParams(17500, 13000, 300, 300, 50, 50, 0), 50, 1000, 300);
    // Maximum capital efficiency
    StrategyParams s2 =
        StrategyParams(CalculationsInitParams(12000, 11000, 700, 200, 30, 20, 0), 30, 20, 100);
    // Maximum protocol safety
    StrategyParams s3 =
        StrategyParams(CalculationsInitParams(12000, 11000, 1000, 100, 10, 5, 0), 10, 5, 100);
    // Maximum protocol revenue
    StrategyParams s4 =
        StrategyParams(CalculationsInitParams(16000, 12500, 1000, 500, 100, 200, 0), 1000, 1000, 0);

    StrategiesTestHandler handler;

    Setup1 s;

    uint256 startTimestamp;

    function setUp() public {
        s = new Setup1();
        s.setParams(s1.params, s1.swapFee, s1.rewarderFee, s1.burntAtSwap);
        s.setUp();
        handler = new StrategiesTestHandler(s);
        targetContract(address(handler));
        targetSender(address(this));
        startTimestamp = block.timestamp;
        console.log("Start timestamp", startTimestamp);
    }

    /// forge-config: default.invariant.runs = 1
    /// forge-config: default.invariant.depth = 2000
    /// forge-config: default.invariant.fail_on_revert = false
    function invariant_strategies() public view {
        if (handler.getStrategyData().globalCounter < 1200) return;
        StrategyData memory d = handler.getStrategyData();

        // logPositions();
        console.log("--------------------------------");
        logStrategyData("Global counter", d.globalCounter, 0);
        logStrategyData("Liquidate", d.counters.liquidate, d.cumulativeAmount.liquidate);
        logStrategyData("Borrow", d.counters.borrow, d.cumulativeAmount.borrow);
        logStrategyData("Repay", d.counters.repay, d.cumulativeAmount.repay);
        logStrategyData("Supply", d.counters.supply, d.cumulativeAmount.supply);
        logStrategyData("Withdraw", d.counters.withdraw, d.cumulativeAmount.withdraw);
        logStrategyData("Swap", d.counters.swap, d.cumulativeAmount.swap);
        logStrategyData("Skip time", d.counters.skipTime, d.cumulativeAmount.skipTime);
        console.log("--------------------------------");
        loqStatistics();
        console.log("--------------------------------");
        console.log("End timestamp", block.timestamp);
        console.log("Elapsed time", block.timestamp - startTimestamp);
        console.log("Elapsed time in days", (block.timestamp - startTimestamp) / 1 days);
        console.log("Elapsed time in months", (block.timestamp - startTimestamp) / 30 days);
        console.log("--------------------------------");
    }

    function logStrategyData(string memory name, uint256 callAmount, uint256 cumulativeAmount)
        internal
        pure
    {
        if (callAmount == 0) {
            console.log(name, "0", "0", "USD");
            return;
        }
        console.log(name, callAmount, cumulativeAmount / 1e18 / callAmount, "USD");
    }

    function loqStatistics() internal view {
        StrategyData memory d = handler.getStrategyData();
        uint256 averageCollateralTVL = d.cumulativeCollateralTVL / d.globalCounter;
        uint256 averageSyntheticAssetsTVL = d.cumulativeSyntheticAssetsTVL / d.globalCounter;

        console.log("Average total collateral value:", averageCollateralTVL / 1e18, "USD");
        console.log(
            "Average total synthetic assets value:", averageSyntheticAssetsTVL / 1e18, "USD"
        );
        console.log(
            "Average capital efficiency:",
            Math.mulDiv(averageSyntheticAssetsTVL, s.pool().WAD(), averageCollateralTVL) / 1e16,
            "bp"
        );
        uint256 protocolRevenue = calculateProtocolRevenue();
        uint256 protocolRevenuePerDay =
            protocolRevenue / ((block.timestamp - startTimestamp) / 1 days);
        console.log("Protocol revenue:", protocolRevenue / 1e18, "USD");
        console.log("Protocol revenue per day:", protocolRevenuePerDay / 1e18, "USD");
        console.log("Protocol revenue per month:", protocolRevenuePerDay * 30 / 1e18, "USD");
        console.log("Protocol revenue per quarter:", protocolRevenuePerDay * 90 / 1e18, "USD");
        console.log("Protocol revenue per year:", protocolRevenuePerDay * 365 / 1e18, "USD");

        uint256 burnAtSwapTotalAmount =
            d.cumulativeAmount.swap * s.exchanger().burntAtSwap() / s.exchanger().PRECISION();
        console.log("Burn at swap total amount:", burnAtSwapTotalAmount / 1e18, "USD");
        uint256 liquidityProviderRevenue = burnAtSwapTotalAmount;
        address[] memory rewardTokens = s.debtShares().rewardTokens();
        for (uint8 i = 0; i < rewardTokens.length; i++) {
            uint256 rewardTokenBalance =
                ERC20Token(rewardTokens[i]).balanceOf(address(s.debtShares()));

            uint256 rewardTokenPrice = s.historicalOracle().getPrice(rewardTokens[i]);
            uint256 rewardTokenPrecision = 10 ** ERC20Token(rewardTokens[i]).decimals();
            liquidityProviderRevenue += Math.mulDiv(
                rewardTokenBalance,
                rewardTokenPrice * s.pool().WAD(),
                rewardTokenPrecision * s.historicalOracle().precision()
            );
        }

        uint256 liquidityProvidersRevenuePerDay =
            liquidityProviderRevenue / ((block.timestamp - startTimestamp) / 1 days);
        uint256 liquidityProvidersAPR =
            Math.mulDiv(liquidityProvidersRevenuePerDay, 365 * 1e18, averageCollateralTVL * 1e14);
        console.log("Liquidity providers revenue:", liquidityProviderRevenue / 1e18, "USD");
        console.log(
            "Liquidity providers revenue per day:", liquidityProvidersRevenuePerDay / 1e18, "USD"
        );
        console.log("Liquidity providers APR:", liquidityProvidersAPR, "bp^-4");

        console.log(
            "Liquidation health factor threshold:",
            s.pool().liquidationHealthFactorThreshold() / 1e16,
            "bp"
        );
        console.log(
            "Liquidation unrecoverable health factor threshold:",
            s.pool().liquidationUnrecoverableHealthFactorThreshold() / 1e16,
            "bp"
        );
    }

    function logPositions() internal view {
        for (uint8 i = 0; i < s.USER_COUNT(); i++) {
            bool isPositionExist = s.pool().isPositionExist(s.getUser(i));
            if (!isPositionExist) {
                console.log(i, "position does not exist");
                continue;
            }
            uint256 healthFactor = s.pool().getHealthFactor(s.getUser(i));
            uint256 totalXUSDDebt = s.poolDataProvider().totalXUSDDebt(s.getUser(i));
            uint256 collateralValue = s.pool().totalPositionCollateralValue(
                s.pool().getPosition(s.getUser(i)).collaterals
            );
            console.log(i, healthFactor / 1e16, totalXUSDDebt / 1e18, collateralValue / 1e18);
        }
    }

    function calculateProtocolRevenue() internal view returns (uint256) {
        address feeReceiver = s.pool().feeReceiver();

        uint256 synthsRevenue = 0;
        address[] memory synths = s.exchanger().synths();
        for (uint8 i = 0; i < synths.length; i++) {
            uint256 synthBalance = ERC20Token(synths[i]).balanceOf(feeReceiver) * s.pool().WAD();
            uint256 synthPrice = s.historicalOracle().getPrice(synths[i]);

            synthsRevenue += Math.mulDiv(synthBalance, synthPrice, s.historicalOracle().precision());
        }
        synthsRevenue = synthsRevenue / s.pool().WAD();

        uint256 collateralTokensRevenue = 0;
        address[] memory collateralTokens = s.pool().collateralTokens();
        for (uint8 i = 0; i < collateralTokens.length; i++) {
            uint256 collateralTokenBalance =
                ERC20Token(collateralTokens[i]).balanceOf(feeReceiver) * s.pool().WAD();
            uint256 collateralTokenPrice = s.historicalOracle().getPrice(collateralTokens[i]);

            collateralTokensRevenue += Math.mulDiv(
                collateralTokenBalance, collateralTokenPrice, s.historicalOracle().precision()
            );
        }
        collateralTokensRevenue = collateralTokensRevenue / s.pool().WAD();

        return synthsRevenue + collateralTokensRevenue;
    }
}
