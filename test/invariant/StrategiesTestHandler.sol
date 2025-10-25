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

    /* ======== ACTION DISPATCHER (NEW) ======== */

    /// @notice The fuzzer will only call this function.
    function executeAction(
        uint8 userIndex,
        uint8 tokenIndex,
        uint256 amount,
        uint256 actionSelector, // its important for type to be as big as possible
        uint8 synthInIndex,
        uint8 synthOutIndex,
        uint256 timeToSkip
    ) public {
        uint256 action = actionSelector % 6;
        if (action == 0) {
            supply(userIndex, tokenIndex, amount);
        } else if (action == 1) {
            withdraw(userIndex, tokenIndex, amount);
        } else if (action == 2) {
            borrow(userIndex, amount);
        } else if (action == 3) {
            repay(userIndex, amount);
        } else if (action == 4) {
            skipTime(timeToSkip);
        } else if (action == 5) {
            swap(userIndex, synthInIndex, synthOutIndex, amount);
        }
    }

    /* ======== ACTIONS (now internal) ======== */

    function supply(uint8 ui, uint8 ti, uint256 supplyAmount) internal setUpUser(ui) {
        address user = s.getUser(ui);
        address token = s.getToken(ti);

        supplyAmount = s.boundUserAmount(ui, supplyAmount);

        if (ERC20Token(token).balanceOf(user) < supplyAmount) {
            supplyAmount = _bound(supplyAmount, 1 ether, ERC20Token(token).balanceOf(user) / 10);
        }

        uint256 hf = s.pool().getHealthFactor(user);

        if (hf > 5 * s.pool().WAD()) return;

        vm.startPrank(user);
        s.pool().supply(token, supplyAmount);
        strategyData.counters.supplyCounter++;
    }

    function withdraw(uint8 ui, uint8 ti, uint256 withdrawAmount) internal setUpUser(ui) {
        address user = s.getUser(ui);
        address token = s.getToken(ti);

        if (!s.pool().isPositionExist(user)) return;

        withdrawAmount = s.boundUserAmount(ui, withdrawAmount);

        (uint256 maxWithdraw,) = s.poolDataProvider().maxWithdraw(user, token);

        withdrawAmount = _bound(withdrawAmount, 1 ether, maxWithdraw);

        vm.startPrank(user);
        s.pool().withdraw(token, withdrawAmount, user);
        strategyData.counters.withdrawCounter++;
    }

    function borrow(uint8 ui, uint256 borrowAmount) internal setUpUser(ui) {
        address user = s.getUser(ui);

        if (!s.pool().isPositionExist(user)) return;

        borrowAmount = s.boundUserAmount(ui, borrowAmount);

        uint256 maxBorrow = s.poolDataProvider().maxXUSDBorrow(user);

        borrowAmount = borrowAmount > maxBorrow ? maxBorrow / 100 * 95 : borrowAmount;

        if (borrowAmount == 0) return;

        vm.startPrank(user);
        s.pool().borrow(borrowAmount, type(uint256).max, user);
        strategyData.counters.borrowCounter++;
    }

    function repay(uint8 ui, uint256 repayAmount) internal setUpUser(ui) {
        address user = s.getUser(ui);
        if (!s.pool().isPositionExist(user)) return;

        repayAmount = s.boundUserAmount(ui, repayAmount);

        uint256 maxRepay = s.poolDataProvider().totalXUSDDebt(user);

        repayAmount = _bound(repayAmount, 1 ether, maxRepay);

        if (s.xusd().balanceOf(user) < repayAmount) return;

        vm.startPrank(user);
        s.pool().repay(repayAmount, type(uint256).max);
        strategyData.counters.repayCounter++;
    }

    function skipTime(uint256 timeToSkip) internal {
        timeToSkip = _bound(timeToSkip, 10 hours, 10 days);
        skip(timeToSkip);
        strategyData.counters.skipTimeCounter++;
        (address[] memory tokens, uint256[] memory shares) =
            s.poolDataProvider().findLiquidationOpportunity(s.getUsers());

        assertEq(tokens.length, shares.length);
        assertEq(tokens.length, s.USER_COUNT());

        for (uint8 i = 0; i < s.USER_COUNT(); i++) {
            if (shares[i] == 0) continue;

            console.log("LIQUIDATING", i, tokens[i], shares[i]);

            _liquidate(i, tokens[i], shares[i]);
        }
    }

    function swap(uint8 ui, uint8 synthInIndex, uint8 synthOutIndex, uint256 amount)
        internal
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
        s.exchanger().finishSwap(user, synthOut, user);
        strategyData.counters.swapCounter++;
    }

    /* ======== INTERNAL ======== */

    function _liquidate(uint8 ui, address token, uint256 shares) private {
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
        s.pool().borrow(s.poolDataProvider().maxXUSDBorrow(user) / 5, type(uint256).max, user);

        vm.stopPrank();
    }

    /* ======== MODIFIERS ======== */

    modifier setUpUser(uint8 index) {
        _setUpUser(index);
        _;
    }
}
