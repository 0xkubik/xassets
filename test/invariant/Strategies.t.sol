// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";
import "test/invariant/StrategiesTestHandler.sol";

import {StdInvariant} from "forge-std/StdInvariant.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract StrategiesTest is Test {
    StrategyParams[] strategies = [
        StrategyParams(
            CalculationsInitParams(16000, 12000, 300, 100, 100, 100), 1000, 500, 500, "s1", true
        ),
        StrategyParams(CalculationsInitParams(14000, 11500, 0, 500, 100, 100), 0, 0, 1000, "s2", true),
        StrategyParams(
            CalculationsInitParams(20000, 15000, 500, 1000, 0, 500), 500, 0, 1000, "s3", false
        ),
        StrategyParams(
            CalculationsInitParams(15000, 13000, 1000, 500, 500, 500), 1000, 0, 200, "s4", false
        )
    ];

    StrategiesTestHandler[] handlers;

    StrategiesTestCaller caller;

    uint256 startTimestamp;

    function setUp() public {
        for (uint8 i = 0; i < strategies.length; i++) {
            if (!strategies[i].isEnabled) continue;

            handlers.push(new StrategiesTestHandler(strategies[i]));
        }
        caller = new StrategiesTestCaller(handlers);
        targetContract(address(caller));
        targetSender(address(this));
        startTimestamp = block.timestamp;
        console.log("Start timestamp", startTimestamp);
    }

    /// forge-config: default.invariant.runs = 1
    /// forge-config: default.invariant.depth = 2000
    /// forge-config: default.invariant.fail_on_revert = false
    function invariant_strategies() public {
        StrategyData memory d = handlers[0].getStrategyData();
        if (d.globalCounter != 2000) return;

        for (uint8 i = 0; i < handlers.length; i++) {
            Report memory report = generateReport(handlers[i]);

            bytes memory encodedReport = abi.encode(report);

            string[] memory inputs = new string[](4);
            inputs[0] = "npx";
            inputs[1] = "ts-node";
            inputs[2] = "test/invariant/scripts/decodeReport.ts";
            inputs[3] = vm.toString(encodedReport);

            bytes memory result = vm.ffi(inputs);
            console.log(string(result));
        }
    }

    function generateReport(StrategiesTestHandler handler)
        public
        view
        returns (Report memory report)
    {
        AdditionalData memory ad;

        Setup1 s = handler.s();

        ad.secondsPassed = block.timestamp - startTimestamp;
        ad.protocolRevenue = calculateProtocolRevenue(handler);
        ad.liquidityProviderRevenue = calculateLiquidityProviderRevenue(handler);
        ad.hfThreshold = s.pool().liquidationHealthFactorThreshold();
        ad.hfUnrecoverableThreshold = s.pool().liquidationUnrecoverableHealthFactorThreshold();
        ad.pps = s.pool().pricePerShare();

        report.additionalData = ad;
        report.strategyParams = handler.getTargetStrategy();
        report.strategyData = handler.getStrategyData();

        return report;
    }

    uint256 public constant WAD = 1e18;

    function calculateLiquidityProviderRevenue(StrategiesTestHandler handler)
        internal
        view
        returns (uint256 liquidityProviderRevenue)
    {
        StrategyData memory d = handler.getStrategyData();
        Setup1 s = handler.s();

        uint256 burnAtSwapTotalAmount =
            d.cumulativeAmount.swap * s.exchanger().burntAtSwap() / s.exchanger().PRECISION();

        liquidityProviderRevenue += burnAtSwapTotalAmount;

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
    }

    function calculateProtocolRevenue(StrategiesTestHandler handler)
        internal
        view
        returns (uint256)
    {
        Setup1 s = handler.s();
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

// StrategyData memory d = handler.getStrategyData();
// uint256 avgCollateralTVL = d.cumulativeCollateralTVL / d.globalCounter;
// uint256 avgSyntheticAssetsTVL = d.cumulativeSyntheticAssetsTVL / d.globalCounter;
// score.capitalEfficiency = Math.mulDiv(avgSyntheticAssetsTVL, WAD, avgCollateralTVL);
// uint256 daysPassed = (block.timestamp - startTimestamp) / 1 days;
// console.log("Average collateral TVL:", avgCollateralTVL / 1e18, "USD");
// console.log("Average synthetic TVL:", avgSyntheticAssetsTVL / 1e18, "USD");
// console.log(unicode"🚨Average capital efficiency:", score.capitalEfficiency / 1e16, "bp");

// uint256 protocolRevenue = calculateProtocolRevenue();
// score.protocolRPD = protocolRevenue / daysPassed;
// console.log("Protocol revenue:", protocolRevenue / 1e18, "USD");
// console.log(unicode"🚨Protocol revenue per day:", score.protocolRPD / 1e18, "USD");
// console.log("Protocol revenue per month:", score.protocolRPD * 30 / 1e18, "USD");
// console.log("Protocol revenue per quarter:", score.protocolRPD * 90 / 1e18, "USD");
// console.log("Protocol revenue per year:", score.protocolRPD * 365 / 1e18, "USD");

// uint256 burnAtSwapTotalAmount =
//     d.cumulativeAmount.swap * s.exchanger().burntAtSwap() / s.exchanger().PRECISION();
// uint256 liquidityProviderRevenue = burnAtSwapTotalAmount;
// address[] memory rewardTokens = s.debtShares().rewardTokens();
// for (uint8 i = 0; i < rewardTokens.length; i++) {
//     uint256 rewardTokenBalance =
//         ERC20Token(rewardTokens[i]).balanceOf(address(s.debtShares()));
//     uint256 rewardTokenPrice = s.historicalOracle().getPrice(rewardTokens[i]);
//     uint256 rewardTokenPrecision = 10 ** ERC20Token(rewardTokens[i]).decimals();
//     liquidityProviderRevenue += Math.mulDiv(
//         rewardTokenBalance,
//         rewardTokenPrice * WAD,
//         rewardTokenPrecision * s.historicalOracle().precision()
//     );
// }
// uint256 lpRPD = liquidityProviderRevenue / daysPassed;
// uint256 lpAPR = Math.mulDiv(lpRPD, 365 * 1e18, avgCollateralTVL);
// console.log("Burn at swap total amount:", burnAtSwapTotalAmount / 1e18, "USD");
// console.log("Liquidity providers revenue:", liquidityProviderRevenue / 1e18, "USD");
// console.log("Liquidity providers revenue per day:", lpRPD / 1e18, "USD");
// console.log("Liquidity providers APR:", lpAPR / 1e14, "bp^-4");

// score.hfThreshold = s.pool().liquidationHealthFactorThreshold();
// score.hfUnrecoverableThreshold = s.pool().liquidationUnrecoverableHealthFactorThreshold();

// console.log(unicode"🚨hf threshold:", score.hfThreshold / 1e16, "bp");
// console.log(
//     unicode"🚨Unrecoverable hf threshold:", score.hfUnrecoverableThreshold / 1e16, "bp"
// );

// uint256 pps = s.pool().pricePerShare();
// score.ppsGrowthPerYear = (pps - WAD) * 365 / daysPassed;
// score.averagePricePerShareDelta = d.cumulativePricePerShareDelta / d.globalCounter;

// console.log("Price per share:", pps, "^-18");
// console.log(unicode"🚨PPS growth per year:", score.ppsGrowthPerYear / 1e16, "bp");
// console.log(
//     unicode"🚨Average price per share delta:", score.averagePricePerShareDelta, "^-18"
// );
// }

/* ======== TOTAL STRATEGY SCORE ======== */

// function calculateScore(StrategyScore memory score)
//     internal
//     view
//     returns (uint256 totalScore)
// {
//     StrategyData memory d = handler.getStrategyData();
//     uint256 daysPassed = (block.timestamp - startTimestamp) / 1 days;

//     uint256 nLiquidations = normalizeInverted(d.counters.liquidate, 0, daysPassed);
//     uint256 nProtocolRPD = normalize(score.protocolRPD, 0, 100 * WAD);
//     uint256 nCapitalEfficiency = normalize(score.capitalEfficiency / 1e16, 0, 100);
//     uint256 nHFThreshold = normalizeInverted(score.hfThreshold / 1e16, 0, 100);
//     uint256 nHFUnrecoverableThreshold =
//         normalizeInverted(score.hfUnrecoverableThreshold / 1e16, 0, 100);
//     uint256 nPpsGrowthPerYear = normalizeInverted(score.ppsGrowthPerYear / 1e16, 0, 10);
//     uint256 nAveragePricePerShareDelta =
//         normalizeInverted(score.averagePricePerShareDelta, WAD / 1e16, WAD);

//     uint256 sLiquidationsScore = nLiquidations * weight.liquidationCount / PRECISION;
//     uint256 sProtocolRPDScore = nProtocolRPD * weight.protocolRPD / PRECISION;
//     uint256 sCapitalEfficiencyScore = nCapitalEfficiency * weight.capitalEfficiency / PRECISION;
//     uint256 sHFThresholdScore = nHFThreshold * weight.hfThreshold / PRECISION;
//     uint256 sHFUnrecoverableThresholdScore =
//         nHFUnrecoverableThreshold * weight.hfUnrecoverableThreshold / PRECISION;
//     uint256 sPpsGrowthPerYearScore = nPpsGrowthPerYear * weight.ppsGrowthPerYear / PRECISION;
//     uint256 sAveragePricePerShareDeltaScore =
//         nAveragePricePerShareDelta * weight.averagePricePerShareDelta / PRECISION;

//     console.log(
//         unicode"SCORE: Liquidations:", sLiquidationsScore, nLiquidations * 100 / PRECISION, "%"
//     );
//     console.log(
//         unicode"SCORE: Protocol RPD:", sProtocolRPDScore, nProtocolRPD * 100 / PRECISION, "%"
//     );
//     console.log(
//         unicode"SCORE: Capital efficiency:",
//         sCapitalEfficiencyScore,
//         nCapitalEfficiency * 100 / PRECISION,
//         "%"
//     );
//     console.log(
//         unicode"SCORE: HF threshold:", sHFThresholdScore, nHFThreshold * 100 / PRECISION, "%"
//     );
//     console.log(
//         unicode"SCORE: Unrecoverable HF threshold:",
//         sHFUnrecoverableThresholdScore,
//         nHFUnrecoverableThreshold * 100 / PRECISION,
//         "%"
//     );
//     console.log(
//         unicode"SCORE: PPS growth per year:",
//         sPpsGrowthPerYearScore,
//         nPpsGrowthPerYear * 100 / PRECISION,
//         "%"
//     );
//     console.log(
//         unicode"SCORE: Average pps delta:",
//         sAveragePricePerShareDeltaScore,
//         nAveragePricePerShareDelta * 100 / PRECISION,
//         "%"
//     );

//     totalScore = sLiquidationsScore + sProtocolRPDScore + sCapitalEfficiencyScore
//         + sHFThresholdScore + sHFUnrecoverableThresholdScore + sPpsGrowthPerYearScore
//         + sAveragePricePerShareDeltaScore;
// }

// /// @notice Normalizes a value to a score between 0 and 10000. Higher value is better.
// function normalize(uint256 value, uint256 min, uint256 max)
//     internal
//     pure
//     returns (uint256 score)
// {
//     if (value <= min) return 0;
//     if (value >= max) return 10000;
//     return (value - min) * 10000 / (max - min);
// }

// /// @notice Normalizes a value to a score between 0 and 10000. Lower value is better.
// function normalizeInverted(uint256 value, uint256 min, uint256 max)
//     internal
//     pure
//     returns (uint256 score)
// {
//     if (value <= min) return 10000;
//     if (value >= max) return 0;
//     return (max - value) * 10000 / (max - min);
// }

// function logPositions() internal view {
//     for (uint8 i = 0; i < s.USER_COUNT(); i++) {
//         bool isPositionExist = s.pool().isPositionExist(s.getUser(i));
//         if (!isPositionExist) {
//             console.log(i, "position does not exist");
//             continue;
//         }
//         uint256 healthFactor = s.pool().getHealthFactor(s.getUser(i));
//         uint256 totalXUSDDebt = s.poolDataProvider().totalXUSDDebt(s.getUser(i));
//         uint256 collateralValue = s.pool().totalPositionCollateralValue(
//             s.pool().getPosition(s.getUser(i)).collaterals
//         );
//         console.log(i, healthFactor / 1e16, totalXUSDDebt / 1e18, collateralValue / 1e18);
//     }
// }
