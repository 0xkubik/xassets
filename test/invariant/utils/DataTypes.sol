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

struct Failure {
    uint256 action; // 0 supply, 1 withdraw, 2 borrow, 3 repay, 4 skipTime, 5-7 swap
    uint256 timestamp;
    bytes reason;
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
    // value of all issued synthetic assets per debt share; growth means investors gain, borrowers lose
    uint256 pps;
    uint256 collateralTVL;
    uint256 syntheticAssetsTVL;
    // positions by zone of the collateral-to-debt ratio C/D
    uint256 positionsFree; // C/D >= R_F
    uint256 positionsBuffer; // R_L <= C/D < R_F
    uint256 positionsLiquidation; // 1 <= C/D < R_L
    uint256 positionsUnbacked; // C/D < 1, including debt left without any collateral
    uint256 positionsUnreadable; // the pool could not compute HF (diagnostics, expected 0)
    // liquidations made during this step
    uint256 liquidations;
    uint256 liquidatedDebt; // xUSD, WAD
    uint256 liquidatedCollateral; // USD, WAD
    // C/D over positions with debt, WAD
    uint256 medianCD;
    uint256 minCD;
    // debt of all borrowers, xUSD WAD; totalDebt / collateralTVL is the realised capital efficiency
    uint256 totalDebt;
    // positions that borrowed back up to R_F during this step (active borrowers)
    uint256 releveraged;
    // the same counts split by the borrower's collateral
    uint256 liquidationsBtc;
    uint256 liquidationsEth;
    uint256 liquidationsSol;
    uint256 unbackedBtc;
    uint256 unbackedEth;
    uint256 unbackedSol;
}

struct Report {
    Tick[] ticks;
    Summary summary;
    Failure[] failures;
    // first failed liquidations: action = index of the borrower, reason = revert data
    Failure[] liquidationFailures;
}
