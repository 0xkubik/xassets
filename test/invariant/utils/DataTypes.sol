// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import {CalculationsInitParams} from "src/modules/pool/_Calculations.sol";

struct Counters {
    uint256 borrow;
    uint256 repay;
    uint256 supply;
    uint256 withdraw;
    uint256 swap;
    uint256 skipTime;
    uint256 liquidate;
}

struct StrategyData {
    uint256 globalCounter;
    uint256 cumulativeCollateralTVL;
    uint256 cumulativeSyntheticAssetsTVL;
    uint256 cumulativePricePerShareDelta;
    Counters succeeded;
    Counters failed;
    Counters skipped;
    Counters cumulativeAmount;
}

struct StrategyParams {
    CalculationsInitParams params;
    uint256 swapFee;
    uint256 rewarderFee;
    uint256 burntAtSwap;
    string name;
    bool isEnabled;
}

struct AdditionalData {
    uint256 secondsPassed;
    uint256 protocolRevenue;
    uint256 liquidityProviderRevenue;
    uint256 hfThreshold;
    uint256 hfUnrecoverableThreshold;
    uint256 pps;
}

struct Report {
    StrategyParams strategyParams;
    StrategyData strategyData;
    AdditionalData additionalData;
}
