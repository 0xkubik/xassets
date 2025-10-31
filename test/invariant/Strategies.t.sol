// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";
import "test/invariant/StrategiesTestHandler.sol";

import {StdInvariant} from "forge-std/StdInvariant.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

struct StrategyScore {
    uint256 liquidationCount;
    uint256 protocolRPD; // RPD = Revenue Per Day
    uint256 capitalEfficiency;
    uint256 hfThreshold;
    uint256 hfUnrecoverableThreshold;
    uint256 ppsGrowthPerYear;
    uint256 averagePricePerShareDelta;
}

struct StrategyParams {
    CalculationsInitParams params;
    uint256 swapFee;
    uint256 rewarderFee;
    uint256 burntAtSwap;
}

contract StrategiesTest is Test {
    uint256 public constant PRECISION = 10000;
    uint256 public constant WAD = 1e18;

    StrategyScore weight = StrategyScore({
        liquidationCount: 25 * PRECISION / 100,
        hfThreshold: 15 * PRECISION / 100,
        hfUnrecoverableThreshold: 10 * PRECISION / 100,
        protocolRPD: 10 * PRECISION / 100,
        capitalEfficiency: 16 * PRECISION / 100,
        ppsGrowthPerYear: 12 * PRECISION / 100,
        averagePricePerShareDelta: 12 * PRECISION / 100
    });

    // Balanced strategy
    StrategyParams s1 =
        StrategyParams(CalculationsInitParams(16000, 12000, 300, 1000, 100, 100, 0), 1000, 500, 500);
    // Maximum capital efficiency
    StrategyParams s2 =
        StrategyParams(CalculationsInitParams(14000, 11500, 100, 300, 100, 100, 0), 1000, 0, 1000);
    // Maximum protocol safety
    StrategyParams s3 =
        StrategyParams(CalculationsInitParams(20000, 15000, 1000, 1000, 1000, 100, 0), 500, 0, 300);
    // Maximum protocol revenue
    StrategyParams s4 =
        StrategyParams(CalculationsInitParams(15000, 12000, 1000, 500, 300, 100, 0), 1000, 300, 200);

    StrategiesTestHandler handler;

    Setup1 s;

    uint256 startTimestamp;

    function setUp() public {
        StrategyParams memory target = s2;
        s = new Setup1();
        s.setParams(target.params, target.swapFee, target.rewarderFee, target.burntAtSwap);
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
        StrategyData memory d = handler.getStrategyData();
        console.log("Global counter", d.globalCounter - d.counters.liquidate);
        if (d.globalCounter - d.counters.liquidate < 1600) return;

        // logPositions();
        console.log("--------------------------------");
        logStrategyData("Global counter", d.globalCounter, 0);
        logStrategyData(unicode"🚨Liquidate", d.counters.liquidate, d.cumulativeAmount.liquidate);
        logStrategyData("Borrow", d.counters.borrow, d.cumulativeAmount.borrow);
        logStrategyData("Repay", d.counters.repay, d.cumulativeAmount.repay);
        logStrategyData("Supply", d.counters.supply, d.cumulativeAmount.supply);
        logStrategyData("Withdraw", d.counters.withdraw, d.cumulativeAmount.withdraw);
        logStrategyData("Swap", d.counters.swap, d.cumulativeAmount.swap);
        logStrategyData("Skip time", d.counters.skipTime, d.cumulativeAmount.skipTime);
        console.log("--------------------------------");
        console.log("End timestamp", block.timestamp);
        console.log("Elapsed time", block.timestamp - startTimestamp);
        console.log("Elapsed time in days", (block.timestamp - startTimestamp) / 1 days);
        console.log("Elapsed time in months", (block.timestamp - startTimestamp) / 30 days);
        console.log("--------------------------------");
        // StrategyScore memory score = loqStatistics();
        // console.log("--------------------------------");
        // console.log("Total score:", calculateScore(score));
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

    function loqStatistics() internal view returns (StrategyScore memory score) {
        StrategyData memory d = handler.getStrategyData();
        uint256 avgCollateralTVL = d.cumulativeCollateralTVL / d.globalCounter;
        uint256 avgSyntheticAssetsTVL = d.cumulativeSyntheticAssetsTVL / d.globalCounter;
        score.capitalEfficiency = Math.mulDiv(avgSyntheticAssetsTVL, WAD, avgCollateralTVL);
        uint256 daysPassed = (block.timestamp - startTimestamp) / 1 days;
        console.log("Average collateral TVL:", avgCollateralTVL / 1e18, "USD");
        console.log("Average synthetic TVL:", avgSyntheticAssetsTVL / 1e18, "USD");
        console.log(unicode"🚨Average capital efficiency:", score.capitalEfficiency / 1e16, "bp");

        uint256 protocolRevenue = calculateProtocolRevenue();
        score.protocolRPD = protocolRevenue / daysPassed;
        console.log("Protocol revenue:", protocolRevenue / 1e18, "USD");
        console.log(unicode"🚨Protocol revenue per day:", score.protocolRPD / 1e18, "USD");
        console.log("Protocol revenue per month:", score.protocolRPD * 30 / 1e18, "USD");
        console.log("Protocol revenue per quarter:", score.protocolRPD * 90 / 1e18, "USD");
        console.log("Protocol revenue per year:", score.protocolRPD * 365 / 1e18, "USD");

        uint256 burnAtSwapTotalAmount =
            d.cumulativeAmount.swap * s.exchanger().burntAtSwap() / s.exchanger().PRECISION();
        uint256 liquidityProviderRevenue = burnAtSwapTotalAmount;
        address[] memory rewardTokens = s.debtShares().rewardTokens();
        for (uint8 i = 0; i < rewardTokens.length; i++) {
            uint256 rewardTokenBalance =
                ERC20Token(rewardTokens[i]).balanceOf(address(s.debtShares()));
            uint256 rewardTokenPrice = s.historicalOracle().getPrice(rewardTokens[i]);
            uint256 rewardTokenPrecision = 10 ** ERC20Token(rewardTokens[i]).decimals();
            liquidityProviderRevenue += Math.mulDiv(
                rewardTokenBalance,
                rewardTokenPrice * WAD,
                rewardTokenPrecision * s.historicalOracle().precision()
            );
        }
        uint256 lpRPD = liquidityProviderRevenue / daysPassed;
        uint256 lpAPR = Math.mulDiv(lpRPD, 365 * 1e18, avgCollateralTVL);
        console.log("Burn at swap total amount:", burnAtSwapTotalAmount / 1e18, "USD");
        console.log("Liquidity providers revenue:", liquidityProviderRevenue / 1e18, "USD");
        console.log("Liquidity providers revenue per day:", lpRPD / 1e18, "USD");
        console.log("Liquidity providers APR:", lpAPR / 1e14, "bp^-4");

        score.hfThreshold = s.pool().liquidationHealthFactorThreshold();
        score.hfUnrecoverableThreshold = s.pool().liquidationUnrecoverableHealthFactorThreshold();

        console.log(unicode"🚨hf threshold:", score.hfThreshold / 1e16, "bp");
        console.log(
            unicode"🚨Unrecoverable hf threshold:", score.hfUnrecoverableThreshold / 1e16, "bp"
        );

        uint256 pps = s.pool().pricePerShare();
        score.ppsGrowthPerYear = (pps - WAD) * 365 / daysPassed;
        score.averagePricePerShareDelta = d.cumulativePricePerShareDelta / d.globalCounter;

        console.log("Price per share:", pps, "^-18");
        console.log(unicode"🚨PPS growth per year:", score.ppsGrowthPerYear / 1e16, "bp");
        console.log(
            unicode"🚨Average price per share delta:", score.averagePricePerShareDelta, "^-18"
        );
    }

    /* ======== TOTAL STRATEGY SCORE ======== */

    function calculateScore(StrategyScore memory score)
        internal
        view
        returns (uint256 totalScore)
    {
        StrategyData memory d = handler.getStrategyData();
        uint256 daysPassed = (block.timestamp - startTimestamp) / 1 days;

        uint256 nLiquidations = normalizeInverted(d.counters.liquidate, 0, daysPassed);
        uint256 nProtocolRPD = normalize(score.protocolRPD, 0, 100 * WAD);
        uint256 nCapitalEfficiency = normalize(score.capitalEfficiency / 1e16, 0, 100);
        uint256 nHFThreshold = normalizeInverted(score.hfThreshold / 1e16, 0, 100);
        uint256 nHFUnrecoverableThreshold =
            normalizeInverted(score.hfUnrecoverableThreshold / 1e16, 0, 100);
        uint256 nPpsGrowthPerYear = normalizeInverted(score.ppsGrowthPerYear / 1e16, 0, 10);
        uint256 nAveragePricePerShareDelta =
            normalizeInverted(score.averagePricePerShareDelta, WAD / 1e16, WAD);

        uint256 sLiquidationsScore = nLiquidations * weight.liquidationCount / PRECISION;
        uint256 sProtocolRPDScore = nProtocolRPD * weight.protocolRPD / PRECISION;
        uint256 sCapitalEfficiencyScore = nCapitalEfficiency * weight.capitalEfficiency / PRECISION;
        uint256 sHFThresholdScore = nHFThreshold * weight.hfThreshold / PRECISION;
        uint256 sHFUnrecoverableThresholdScore =
            nHFUnrecoverableThreshold * weight.hfUnrecoverableThreshold / PRECISION;
        uint256 sPpsGrowthPerYearScore = nPpsGrowthPerYear * weight.ppsGrowthPerYear / PRECISION;
        uint256 sAveragePricePerShareDeltaScore =
            nAveragePricePerShareDelta * weight.averagePricePerShareDelta / PRECISION;

        console.log(
            unicode"SCORE: Liquidations:", sLiquidationsScore, nLiquidations * 100 / PRECISION, "%"
        );
        console.log(
            unicode"SCORE: Protocol RPD:", sProtocolRPDScore, nProtocolRPD * 100 / PRECISION, "%"
        );
        console.log(
            unicode"SCORE: Capital efficiency:",
            sCapitalEfficiencyScore,
            nCapitalEfficiency * 100 / PRECISION,
            "%"
        );
        console.log(
            unicode"SCORE: HF threshold:", sHFThresholdScore, nHFThreshold * 100 / PRECISION, "%"
        );
        console.log(
            unicode"SCORE: Unrecoverable HF threshold:",
            sHFUnrecoverableThresholdScore,
            nHFUnrecoverableThreshold * 100 / PRECISION,
            "%"
        );
        console.log(
            unicode"SCORE: PPS growth per year:",
            sPpsGrowthPerYearScore,
            nPpsGrowthPerYear * 100 / PRECISION,
            "%"
        );
        console.log(
            unicode"SCORE: Average pps delta:",
            sAveragePricePerShareDeltaScore,
            nAveragePricePerShareDelta * 100 / PRECISION,
            "%"
        );

        totalScore = sLiquidationsScore + sProtocolRPDScore + sCapitalEfficiencyScore
            + sHFThresholdScore + sHFUnrecoverableThresholdScore + sPpsGrowthPerYearScore
            + sAveragePricePerShareDeltaScore;
    }

    /// @notice Normalizes a value to a score between 0 and 10000. Higher value is better.
    function normalize(uint256 value, uint256 min, uint256 max)
        internal
        pure
        returns (uint256 score)
    {
        if (value <= min) return 0;
        if (value >= max) return 10000;
        return (value - min) * 10000 / (max - min);
    }

    /// @notice Normalizes a value to a score between 0 and 10000. Lower value is better.
    function normalizeInverted(uint256 value, uint256 min, uint256 max)
        internal
        pure
        returns (uint256 score)
    {
        if (value <= min) return 10000;
        if (value >= max) return 0;
        return (max - value) * 10000 / (max - min);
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
            uint256 synthBalance = ERC20Token(synths[i]).balanceOf(feeReceiver) * WAD;
            uint256 synthPrice = s.historicalOracle().getPrice(synths[i]);

            synthsRevenue += Math.mulDiv(synthBalance, synthPrice, s.historicalOracle().precision());
        }
        synthsRevenue = synthsRevenue / WAD;

        uint256 collateralTokensRevenue = 0;
        address[] memory collateralTokens = s.pool().collateralTokens();
        for (uint8 i = 0; i < collateralTokens.length; i++) {
            uint256 collateralTokenBalance =
                ERC20Token(collateralTokens[i]).balanceOf(feeReceiver) * WAD;
            uint256 collateralTokenPrice = s.historicalOracle().getPrice(collateralTokens[i]);

            collateralTokensRevenue += Math.mulDiv(
                collateralTokenBalance, collateralTokenPrice, s.historicalOracle().precision()
            );
        }
        collateralTokensRevenue = collateralTokensRevenue / WAD;

        return synthsRevenue + collateralTokensRevenue;
    }
}
