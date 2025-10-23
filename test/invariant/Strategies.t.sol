// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";
import "test/invariant/StrategiesTestHandler.sol";

contract StrategiesTest is Test {
    CalculationsInitParams s1 = CalculationsInitParams(20000, 15000, 300, 200, 50, 50, 0);
    CalculationsInitParams s2 = CalculationsInitParams(15000, 12000, 700, 500, 30, 20, 0);
    CalculationsInitParams s3 = CalculationsInitParams(12000, 11000, 1000, 100, 10, 5, 0);
    CalculationsInitParams s4 = CalculationsInitParams(16000, 12500, 1000, 800, 80, 100, 0);
    CalculationsInitParams s5 = CalculationsInitParams(15000, 12500, 1500, 400, 40, 30, 0);
    CalculationsInitParams s6 = CalculationsInitParams(13500, 11500, 800, 200, 20, 15, 0);
    CalculationsInitParams s7 = CalculationsInitParams(11000, 10500, 500, 50, 5, 1, 0);

    StrategiesTestHandler handler;

    Setup1 s;

    function setUp() public {
        s = new Setup1();
        s.setParams(s1);
        s.setUp();
        handler = new StrategiesTestHandler(s);
        targetContract(address(handler));

        console.log("gold price", s.historicalOracle().getPrice(address(s.gold())), block.timestamp);
        console.log("aapl price", s.historicalOracle().getPrice(address(s.aapl())), block.timestamp);
        console.log("msft price", s.historicalOracle().getPrice(address(s.msft())), block.timestamp);
    }

    /// forge-config: default.invariant.runs = 1
    /// forge-config: default.invariant.depth = 100
    function invariant_strategies() public {
        // console.log(block.chainid, block.timestamp);
        // for (uint8 ui = 0; ui < s.USER_COUNT(); ui++) {
        // address user = s.getUser(ui);
        // console.log("User", ui, user, user.balance);
        // console.log(
        //     s.usdc().balanceOf(user),
        //     s.wbtc().balanceOf(user),
        //     s.weth().balanceOf(user),
        //     s.xusd().balanceOf(user)
        // );
        // console.log(
        //     s.tsla().balanceOf(user),
        //     s.msft().balanceOf(user),
        //     s.aapl().balanceOf(user),
        //     s.gold().balanceOf(user)
        // );
        // console.log(s.pool().isPositionExist(user));
        // }
        console.log("Liquidation counter", handler.liquidationCounter());
        console.log("Liquidation counter", s.liquidationCounter());

        console.log("gold price", s.historicalOracle().getPrice(address(s.gold())), block.timestamp);
        console.log("aapl price", s.historicalOracle().getPrice(address(s.aapl())), block.timestamp);
        console.log("msft price", s.historicalOracle().getPrice(address(s.msft())), block.timestamp);
    }
}
