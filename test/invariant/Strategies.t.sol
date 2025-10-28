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
    StrategyParams s1 =
        StrategyParams(CalculationsInitParams(15000, 11000, 300, 200, 50, 50, 0), 50, 1000, 100);
    StrategyParams s2 =
        StrategyParams(CalculationsInitParams(15000, 12000, 700, 200, 30, 20, 0), 30, 20, 100);
    StrategyParams s3 =
        StrategyParams(CalculationsInitParams(12000, 11000, 1000, 100, 10, 5, 0), 10, 5, 100);
    StrategyParams s4 =
        StrategyParams(CalculationsInitParams(16000, 12500, 1000, 800, 80, 100, 0), 80, 100, 100);
    StrategyParams s5 =
        StrategyParams(CalculationsInitParams(15000, 12500, 1500, 400, 40, 30, 0), 40, 30, 100);
    StrategyParams s6 =
        StrategyParams(CalculationsInitParams(13500, 11500, 800, 200, 20, 15, 0), 20, 15, 100);
    StrategyParams s7 =
        StrategyParams(CalculationsInitParams(11000, 10500, 500, 50, 5, 1, 0), 5, 1, 100);

    StrategiesTestHandler handler;

    Setup1 s;

    function setUp() public {
        s = new Setup1();
        s.setParams(s1.params, s1.swapFee, s1.rewarderFee, s1.burntAtSwap);
        s.setUp();
        handler = new StrategiesTestHandler(s);
        targetContract(address(handler));
        targetSender(address(this));
        console.log("Block number", block.number, "Timestamp", block.timestamp);

        console.log("AAPL price", s.historicalOracle().getPrice(address(s.aapl())));
        console.log("MSFT price", s.historicalOracle().getPrice(address(s.msft())));
        console.log("WETH price", s.historicalOracle().getPrice(address(s.weth())));
        console.log("XAU price", s.historicalOracle().getPrice(address(s.gold())));
        console.log("WBTC price", s.historicalOracle().getPrice(address(s.wbtc())));
        console.log("USDC price", s.historicalOracle().getPrice(address(s.usdc())));
        console.log("XUSD price", s.historicalOracle().getPrice(address(s.xusd())));
    }

    /// forge-config: default.invariant.runs = 1
    /// forge-config: default.invariant.depth = 2000
    /// forge-config: default.invariant.fail_on_revert = false
    function invariant_strategies() public view {
        console.log("--------------------------------");
        logStrategyData();
        console.log("--------------------------------");
        loqStatistics();
        console.log("--------------------------------");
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

        console.log("Block number", block.number, "Timestamp", block.timestamp);
        console.log("AAPL price", s.historicalOracle().getPrice(address(s.aapl())));
        console.log("MSFT price", s.historicalOracle().getPrice(address(s.msft())));
        console.log("WETH price", s.historicalOracle().getPrice(address(s.weth())));
        console.log("XAU price", s.historicalOracle().getPrice(address(s.gold())));
        console.log("WBTC price", s.historicalOracle().getPrice(address(s.wbtc())));
        console.log("USDC price", s.historicalOracle().getPrice(address(s.usdc())));
        console.log("XUSD price", s.historicalOracle().getPrice(address(s.xusd())));
    }

    function logStrategyData() public view {
        StrategyData memory d = handler.getStrategyData();

        console.log("Liquidation:", d.counters.liquidateCounter);
        console.log("Borrow:", d.counters.borrowCounter);
        console.log("Repay:", d.counters.repayCounter);
        console.log("Supply:", d.counters.supplyCounter);
        console.log("Withdraw:", d.counters.withdrawCounter);
        console.log("Skip time:", d.counters.skipTimeCounter);
    }

    function loqStatistics() public view {
        uint256 collateralTVL = calculateCollateralTVL();
        if (collateralTVL == 0) {
            console.log("Collateral TVL is 0");
            return;
        }
        uint256 syntheticAssetsTVL = calculateSyntheticAssetsTVL();

        console.log("Collateral TVL:", collateralTVL / 1e18, "USD");
        console.log("Synthetic assets TVL:", syntheticAssetsTVL / 1e18, "USD");

        console.log(
            "Capital efficiency:",
            Math.mulDiv(syntheticAssetsTVL, s.pool().WAD(), collateralTVL) / 1e16,
            "bp"
        );
        uint256 protocolRevenue = calculateProtocolRevenue();
        console.log("Protocol revenue:", protocolRevenue / 1e18, "USD");

        uint256 liquidityProviderRevenue;
        address[] memory rewardTokens = s.debtShares().rewardTokens();
        for (uint8 i = 0; i < rewardTokens.length; i++) {
            uint256 rewardTokenBalance =
                ERC20Token(rewardTokens[i]).balanceOf(address(s.debtShares()));

            uint256 rewardTokenPrice = s.historicalOracle().getPrice(rewardTokens[i]);
            uint256 rewardTokenPrecision = 10 ** ERC20Token(rewardTokens[i]).decimals();
            liquidityProviderRevenue += Math.mulDiv(
                rewardTokenBalance,
                rewardTokenPrice,
                rewardTokenPrecision * s.historicalOracle().precision()
            );
        }

        console.log("Liquidity provider revenue:", liquidityProviderRevenue, "USD");
    }

    function calculateProtocolRevenue() public view returns (uint256) {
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

    function calculateCollateralTVL() public view returns (uint256 tvl) {
        for (uint8 i = 0; i < s.USER_COUNT(); i++) {
            address user = s.getUser(i);
            if (!s.pool().isPositionExist(user)) continue;
            tvl += s.pool().totalPositionCollateralValue(s.pool().getPosition(user).collaterals);
        }
    }

    function calculateSyntheticAssetsTVL() public view returns (uint256) {
        return s.pool().totalFundsOnPlatforms();
    }
}
