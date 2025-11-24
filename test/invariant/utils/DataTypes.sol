// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import {CalculationsInitParams} from "src/modules/pool/_Calculations.sol";

struct Actions {
    uint256 borrow;
    uint256 repay;
    uint256 supply;
    uint256 withdraw;
    uint256 swap;
    uint256 skipTime;
    uint256 liquidate;
}

struct Counters {
    uint256 globalCounter;
    Actions succeeded;
    Actions failed;
    Actions skipped;
    Actions cumulativeAmount;
}

struct StrategyParams {
    CalculationsInitParams params;
    uint256 swapFee;
    uint256 rewarderFee;
    uint256 burntAtSwap;
    string name;
    bool isEnabled;
}

struct Summary {
    uint256 secondsPassed;
    uint256 hfThreshold;
    uint256 hfUnrecoverableThreshold;
    Counters counters;
    StrategyParams strategyParams;
}

struct Tick {
    uint256 timestamp;
    uint256 protocolRevenue;
    uint256 liquidityProviderRevenue;
    uint256 avgHF;
    uint256 pps;
    uint256 syntheticAssetsTVL;
    uint256 collateralTVL;
}

struct Report {
    Tick[] ticks;
    Summary summary;
}
