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
    uint256 public constant WAD = 1e18;
    Setup1 public s;

    StrategyData strategyData;

    constructor(Setup1 _setup1) {
        s = _setup1;

        // address liquidator = s.liquidator();
        // vm.deal(liquidator, 1000 ether);
        // vm.startPrank(liquidator);
        // uint256 liquidatorXUSDBalance = 100_000_000 ether;
        // s.usdc().mint(liquidator, liquidatorXUSDBalance);
        // s.usdc().approve(address(s.pool()), type(uint256).max);
        // s.pool().supplyAndBorrow(
        //     address(s.usdc()),
        //     liquidatorXUSDBalance,
        //     liquidatorXUSDBalance / s.pool().getCurrentCollateralRatio() * 10,
        //     type(uint256).max,
        //     liquidator
        // );
        // vm.stopPrank();
    }

    function getStrategyData() public view returns (StrategyData memory) {
        return strategyData;
    }

    /* ======== ACTION DISPATCHER (NEW) ======== */

    // /// @notice The fuzzer will only call this function.
    // function executeAction(
    //     uint8 userIndex,
    //     uint8 tokenIndex,
    //     uint256 amount,
    //     uint256 actionSelector, // its important for type to be as big as possible
    //     uint8 synthInIndex,
    //     uint8 synthOutIndex,
    //     uint256 timeToSkip
    // ) public {
    //     uint256 action = actionSelector % 6;
    //     if (action == 0) {
    //         supply(userIndex, tokenIndex, amount);
    //     } else if (action == 1) {
    //         withdraw(userIndex, tokenIndex, amount);
    //     } else if (action == 2) {
    //         borrow(userIndex, amount);
    //     } else if (action == 3) {
    //         repay(userIndex, amount);
    //     } else if (action == 4) {
    //         skipTime(timeToSkip);
    //     } else if (action == 5) {
    //         swap(userIndex, synthInIndex, synthOutIndex, amount);
    //     }
    // }

    /* ======== ACTIONS (now internal) ======== */

    function withdraw(uint256 ui, uint256 ti, uint256 withdrawAmount) public setUpUser(ui) {
        address user = s.getUser(ui);
        address token = s.getToken(ti);

        vm.assume(s.pool().isPositionExist(user));

        withdrawAmount = s.boundUserAmount(ui, withdrawAmount);

        (uint256 maxWithdraw,) = s.poolDataProvider().maxWithdraw(user, token);
        uint256 minWithdraw = maxWithdraw > WAD ? WAD : 0;
        withdrawAmount = _bound(withdrawAmount, minWithdraw, maxWithdraw);

        vm.assume(withdrawAmount > 1e10);

        vm.startPrank(user);
        s.pool().withdraw(token, withdrawAmount, user);
        strategyData.counters.withdrawCounter++;
    }

    function borrow(uint256 ui, uint256 borrowAmount) public setUpUser(ui) {
        address user = s.getUser(ui);

        vm.assume(s.pool().isPositionExist(user));

        borrowAmount = s.boundUserAmount(ui, borrowAmount);

        uint256 maxBorrow = s.poolDataProvider().maxXUSDBorrow(user);
        uint256 minBorrow = maxBorrow > WAD ? WAD : 0;
        borrowAmount = _bound(borrowAmount, minBorrow, maxBorrow);

        vm.assume(borrowAmount > 1e10);

        vm.startPrank(user);
        s.pool().borrow(borrowAmount, type(uint256).max, user);
        strategyData.counters.borrowCounter++;
    }

    function supply(uint256 ui, uint256 ti, uint256 supplyAmount) public setUpUser(ui) {
        address user = s.getUser(ui);
        address token = s.getToken(ti);

        supplyAmount = s.boundUserAmount(ui, supplyAmount);

        uint256 balance = ERC20Token(token).balanceOf(user);
        uint256 minSupply = balance > WAD ? WAD : 0;
        supplyAmount = _bound(supplyAmount, minSupply, balance);

        vm.assume(s.pool().getHealthFactor(user) < 4 * s.pool().WAD());

        vm.assume(supplyAmount > 1e5);

        vm.startPrank(user);
        s.pool().supply(token, supplyAmount);
        strategyData.counters.supplyCounter++;
    }

    function repay(uint256 ui, uint256 repayAmount) public setUpUser(ui) {
        address user = s.getUser(ui);
        vm.assume(s.pool().isPositionExist(user));

        repayAmount = s.boundUserAmount(ui, repayAmount);

        uint256 balance = s.xusd().balanceOf(user);
        repayAmount = _bound(repayAmount, 0, balance);

        uint256 maxRepay = s.poolDataProvider().totalXUSDDebt(user);
        uint256 minRepay = maxRepay > WAD ? WAD : 0;
        repayAmount = _bound(repayAmount, minRepay, maxRepay);

        vm.assume(repayAmount > 1e10);

        vm.startPrank(user);
        s.pool().repay(repayAmount, type(uint256).max);
        strategyData.counters.repayCounter++;
    }

    function skipTime(uint256 timeToSkip) public {
        timeToSkip = _bound(timeToSkip, 7 days, 14 days);
        vm.assume(block.timestamp + timeToSkip < 1761053957);
        skip(timeToSkip);
        strategyData.counters.skipTimeCounter++;
        s.historicalOracle().updateCurrentPrices();

        // (address[] memory tokens, uint256[] memory shares) =
        //     s.poolDataProvider().findLiquidationOpportunity(s.getUsers());

        // assertEq(tokens.length, shares.length);
        // assertEq(tokens.length, s.USER_COUNT());

        // for (uint8 i = 0; i < s.USER_COUNT(); i++) {
        //     if (shares[i] == 0) continue;

        //     console.log("LIQUIDATING", i, tokens[i], shares[i]);

        //     _liquidate(i, tokens[i], shares[i]);
        // }
    }

    function swap(uint256 ui, uint256 synthInIndex, uint256 synthOutIndex, uint256 amount)
        public
        setUpUser(ui)
    {
        address user = s.getUser(ui);

        amount = s.boundUserAmount(ui, amount);

        address[] memory synths = s.exchanger().synths();

        uint256 swapAmount;
        uint256 synthToCheckLeft = synths.length;

        do {
            swapAmount = _bound(
                amount, 0, ERC20Token(synths[++synthInIndex % synths.length]).balanceOf(user)
            );
        } while (swapAmount == 0 && synthToCheckLeft-- > 0);

        vm.assume(swapAmount > 1e5);

        address synthIn = s.getSynth(synthInIndex);
        address synthOut = s.getSynth(synthOutIndex);

        if (synthIn == synthOut) {
            uint256 _synthOutIndex;
            unchecked {
                _synthOutIndex = synthOutIndex + 1;
            }
            synthOut = s.getSynth(_synthOutIndex);
        }

        vm.startPrank(user);
        s.exchanger().swap{value: s.exchanger().getFinishSwapFee()}(
            synthIn, synthOut, swapAmount, 0, user
        );
        s.exchanger().finishSwap(user, synthOut, user);
        strategyData.counters.swapCounter++;
    }

    function swap2(uint256 ui, uint256 synthInIndex, uint256 synthOutIndex, uint256 amount)
        public
    {
        swap(ui, synthInIndex, synthOutIndex, amount);
    }

    function swap3(uint256 ui, uint256 synthInIndex, uint256 synthOutIndex, uint256 amount)
        public
    {
        swap(ui, synthInIndex, synthOutIndex, amount);
    }

    /* ======== INTERNAL ======== */

    function _liquidate(uint256 ui, address token, uint256 shares) private {
        vm.startPrank(s.liquidator());
        s.pool().liquidate(s.getUser(ui), token, 0, shares, address(this));
        strategyData.counters.liquidateCounter++;
    }

    /* ======== HELPERS ======== */

    function _setUpUser(uint256 index) internal {
        address user = s.getUser(index);
        index = uint8(index % s.USER_COUNT());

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

    modifier setUpUser(uint256 index) {
        _setUpUser(index);
        _;
    }
}
