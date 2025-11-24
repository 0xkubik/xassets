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
        StrategyParams(
            CalculationsInitParams(14000, 11500, 0, 500, 100, 100), 0, 0, 1000, "s2", false
        ),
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
        Summary memory summary = handlers[0].getSummary();
        if (summary.counters.globalCounter != 2000) return;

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

        return Report(ticks, summary);
    }
}

