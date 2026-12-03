// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";
import "test/invariant/StrategiesTestHandler.sol";

import {StdInvariant} from "forge-std/StdInvariant.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract StrategiesTest is Test {
    // The buffer zone is fixed at R_F - R_L = 0.40; the strategies move both thresholds together,
    // from R_L = 1.1 to 1.6. CalculationsInitParams: (R_F, R_L, liquidationPenalty,
    // liquidationBonus P = 5%, loanFee, stabilityFee), basis points of 1e4; every fee is zero.
    StrategyParams[] strategies = [
        StrategyParams(CalculationsInitParams(15000, 11000, 0, 500, 0, 0), 0, 0, 0, "s1", true),
        StrategyParams(CalculationsInitParams(16000, 12000, 0, 500, 0, 0), 0, 0, 0, "s2", true),
        StrategyParams(CalculationsInitParams(17000, 13000, 0, 500, 0, 0), 0, 0, 0, "s3", true),
        StrategyParams(CalculationsInitParams(18000, 14000, 0, 500, 0, 0), 0, 0, 0, "s4", true),
        StrategyParams(CalculationsInitParams(19000, 15000, 0, 500, 0, 0), 0, 0, 0, "s5", true),
        StrategyParams(CalculationsInitParams(20000, 16000, 0, 500, 0, 0), 0, 0, 0, "s6", true)
    ];

    /// @dev Must equal default.invariant.depth below: the report is written on the last call.
    ///      A time step falls on about one call in ten (10.5% in a test run), so 4200 calls give
    ///      about 440 attempts for the 365 five-day steps of the window; the spare calls run after
    ///      the window has ended. A run that fell short ends before November 2025 (check the last tick).
    uint256 constant DEPTH = 4200;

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
    /// forge-config: default.invariant.depth = 4200
    /// forge-config: default.invariant.fail_on_revert = false
    function invariant_strategies() public {
        Summary memory summary = handlers[0].getSummary();
        if (summary.counters.globalCounter != DEPTH) return;

        for (uint8 i = 0; i < handlers.length; i++) {
            Report memory report = getReport(handlers[i]);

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

    // important to be as separate function to be able to work with in decodeReport.ts
    function getReport(StrategiesTestHandler handler) public view returns (Report memory) {
        Summary memory summary = handler.getSummary();
        Tick[] memory ticks = handler.getTicks();

        summary.hfThreshold = handler.s().pool().getMinHealthFactorForBorrow();
        summary.hfUnrecoverableThreshold = handler.s().pool().getMinHealthFactorForBorrow();
        summary.secondsPassed = block.timestamp - startTimestamp;

        return Report(ticks, summary, handler.getFailures(), handler.getLiquidationFailures());
    }
}

