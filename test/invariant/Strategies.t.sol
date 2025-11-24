// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";
import "test/invariant/StrategiesTestHandler.sol";

import {StdInvariant} from "forge-std/StdInvariant.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract StrategiesTest is Test {
    StrategyParams[] strategies = [
        // selected by team
        StrategyParams(
            CalculationsInitParams(20000, 13000, 700, 500, 500, 200), 1000, 0, 600, "team", true
        ),
        // capital efficient
        StrategyParams(
            CalculationsInitParams(15000, 11000, 0, 300, 0, 0), 0, 0, 0, "efficient", true
        ),
        // protocol safe
        StrategyParams(
            CalculationsInitParams(30000, 15000, 1000, 1000, 0, 500), 0, 0, 1000, "safe", true
        ),
        // high protocol revenue
        StrategyParams(
            CalculationsInitParams(15000, 13000, 1000, 500, 500, 500), 1000, 0, 200, "revenue", true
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

