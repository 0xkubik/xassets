// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";

struct Counters {
    uint256 borrowCounter;
    uint256 repayCounter;
    uint256 supplyCounter;
    uint256 withdrawCounter;
    uint256 swapCounter;
    uint256 skipTimeCounter;
    uint256 liquidateCounter;
}

struct StrategyData {
    Counters counters;
}

contract StrategiesTestHandler is Test {
    Setup1 public s;

    StrategyData strategyData;

    constructor(Setup1 _setup1) {
        s = _setup1;
        _setup1.setUp();

        address liquidator = s.liquidator();

        vm.deal(liquidator, 1000 ether);
        vm.startPrank(liquidator);
        uint256 liquidatorXUSDBalance = 100_000_000 ether;
        s.usdc().mint(liquidator, liquidatorXUSDBalance);
        s.usdc().approve(address(s.pool()), type(uint256).max);
        s.pool().supplyAndBorrow(
            address(s.usdc()),
            liquidatorXUSDBalance,
            liquidatorXUSDBalance / s.pool().getCurrentCollateralRatio() * 10,
            type(uint256).max,
            liquidator
        );
        vm.stopPrank();
    }

    function getStrategyData() public view returns (StrategyData memory) {
        return strategyData;
    }

    /* ======== PUBLIC ======== */

    function supply(uint8 ui, uint8 ti, uint256 supplyAmount) public setUpUser(ui) {
        address user = s.getUser(ui);
        address token = s.getToken(ti);

        supplyAmount = s.boundUserAmount(ui, supplyAmount);

        if (ERC20Token(token).balanceOf(user) < supplyAmount) {
            supplyAmount = ERC20Token(token).balanceOf(user);
        }

        if (supplyAmount == 0) return;

        vm.startPrank(user);
        s.pool().supply(token, supplyAmount);
        strategyData.counters.supplyCounter++;
    }

    function withdraw(uint8 ui, uint8 ti, uint256 withdrawAmount) public setUpUser(ui) {
        address user = s.getUser(ui);

        if (!s.pool().isPositionExist(user)) return;

        withdrawAmount = s.boundUserAmount(ui, withdrawAmount);
        address token = s.getToken(ti);

        (uint256 maxWithdraw,) = s.poolDataProvider().maxWithdraw(user, token);

        withdrawAmount = _bound(withdrawAmount, 0, maxWithdraw / 100 * 90);

        if (withdrawAmount == 0) return;

        vm.startPrank(user);
        s.pool().withdraw(token, withdrawAmount, user);
        strategyData.counters.withdrawCounter++;
    }

    function borrow(uint8 ui, uint256 borrowAmount) public setUpUser(ui) {
        address user = s.getUser(ui);

        if (!s.pool().isPositionExist(user)) return;

        borrowAmount = s.boundUserAmount(ui, borrowAmount);

        uint256 maxBorrow = s.poolDataProvider().maxXUSDBorrow(user);

        borrowAmount = _bound(borrowAmount, 0, maxBorrow / 100 * 90);

        if (borrowAmount == 0) return;

        vm.startPrank(user);
        s.pool().borrow(borrowAmount, type(uint256).max, user);
        strategyData.counters.borrowCounter++;
    }

    function repay(uint8 ui, uint256 repayAmount) public setUpUser(ui) {
        address user = s.getUser(ui);
        if (!s.pool().isPositionExist(user)) return;

        repayAmount = s.boundUserAmount(ui, repayAmount);

        uint256 maxRepay = s.poolDataProvider().totalXUSDDebt(user);

        repayAmount = repayAmount > maxRepay ? maxRepay : repayAmount;

        if (s.xusd().balanceOf(user) < repayAmount) repayAmount = s.xusd().balanceOf(user);

        if (repayAmount == 0) return;

        vm.startPrank(user);
        s.pool().repay(repayAmount, type(uint256).max);
        strategyData.counters.repayCounter++;
    }

    function skipTime() public {
        skip(10 days);
        strategyData.counters.skipTimeCounter++;
        (address[] memory tokens, uint256[] memory shares) =
            s.poolDataProvider().findLiquidationOpportunity(s.getUsers());

        assertEq(tokens.length, shares.length);
        assertEq(tokens.length, s.USER_COUNT());

        for (uint8 i = 0; i < s.USER_COUNT(); i++) {
            if (shares[i] == 0) continue;

            liquidate(i, tokens[i], shares[i]);
        }
    }

    function swap(uint8 ui, uint8 synthInIndex, uint8 synthOutIndex, uint256 amount)
        public
        setUpUser(ui)
    {
        address user = s.getUser(ui);

        address synthIn = s.getSynth(synthInIndex);
        address synthOut = s.getSynth(synthOutIndex);

        if (synthIn == synthOut) {
            uint8 _synthOutIndex;
            unchecked {
                _synthOutIndex = synthOutIndex + 1;
            }
            synthOut = s.getSynth(_synthOutIndex);
        }

        if (ERC20Token(synthIn).balanceOf(user) < amount) {
            amount = ERC20Token(synthIn).balanceOf(user);
        }

        if (amount == 0) return;

        vm.startPrank(user);
        s.exchanger().swap{value: s.exchanger().getFinishSwapFee()}(
            synthIn, synthOut, amount, 0, user
        );
        strategyData.counters.swapCounter++;
    }

    /* ======== INTERNAL ======== */

    function liquidate(uint8 ui, address token, uint256 shares) private {
        vm.startPrank(s.liquidator());
        s.pool().liquidate(s.getUser(ui), token, 0, shares, address(this));
        strategyData.counters.liquidateCounter++;
    }

    /* ======== HELPERS ======== */

    function _setUpUser(uint8 index) internal {
        address user = s.getUser(index);
        index = index % s.USER_COUNT();

        if (user.balance > 1 ether) return;

        uint256 amount = uint256(1000 ether) * (index + 1);

        vm.deal(user, amount);

        vm.startPrank(user);

        s.usdc().mint(user, amount);
        s.wbtc().mint(user, uint256(0.01 ether) * (index + 1));
        s.weth().deposit{value: uint256(0.35 ether) * (index + 1)}();

        s.usdc().approve(address(s.pool()), type(uint256).max);
        s.wbtc().approve(address(s.pool()), type(uint256).max);
        s.weth().approve(address(s.pool()), type(uint256).max);

        s.xusd().approve(address(s.exchanger()), type(uint256).max);
        s.gold().approve(address(s.exchanger()), type(uint256).max);
        s.aapl().approve(address(s.exchanger()), type(uint256).max);
        s.msft().approve(address(s.exchanger()), type(uint256).max);

        s.pool().supply(address(s.usdc()), s.usdc().balanceOf(user) / 10);

        console.log("SETUP USER FINISHED", index, user.balance / 1e18);
        console.log(
            s.usdc().balanceOf(user) / 1e18,
            s.wbtc().balanceOf(user) / 1e18,
            s.weth().balanceOf(user) / 1e18
        );

        vm.stopPrank();
    }

    /* ======== MODIFIERS ======== */

    modifier setUpUser(uint8 index) {
        _setUpUser(index);
        _;
    }
}
