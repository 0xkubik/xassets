// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";

contract StrategiesTestCaller {
    StrategiesTestHandler public handler;

    constructor(StrategiesTestHandler _handler) {
        handler = _handler;
    }

    function call(
        uint256 entropy1,
        uint256 entropy2,
        uint256 entropy3,
        uint256 entropy4,
        uint256 entropy5
    ) public {
        handler.incrementGlobalCounter();
        try handler.executeAction(entropy1, entropy2, entropy3, entropy4, entropy5) {} catch {}
    }
}

contract StrategiesTestHandler is Test {
    uint256 public constant WAD = 1e18;

    Setup1 public s;

    StrategyData strategyData;

    constructor(Setup1 _setup1) {
        s = _setup1;

        address liquidator = s.liquidator();
        vm.deal(liquidator, 1000 ether);
        s.usdc().approve(address(s.pool()), type(uint256).max);
        deal(address(s.xusd()), liquidator, 1e50, false);
        // vm.startPrank(liquidator);
        // uint256 liquidatorXUSDBalance = 100_000_000 ether;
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

    function incrementGlobalCounter() public {
        strategyData.globalCounter++;
    }

    /* ======== ACTIONS (now internal) ======== */

    function skipTime(uint256 timeToSkip) public {
        timeToSkip = _bound(timeToSkip, 1 days, 7 days);
        vm.assume(block.timestamp + timeToSkip < 1761053957);
        skip(timeToSkip);
        s.historicalOracle().updateCurrentPrices();
        strategyData.counters.skipTime++;

        (address[] memory tokens, uint256[] memory shares) =
            s.poolDataProvider().findLiquidationOpportunity(s.getUsers());

        uint256 unrecoverableThreshold = s.pool().liquidationUnrecoverableHealthFactorThreshold();

        for (uint256 i = 0; i < s.USER_COUNT(); i++) {
            if (shares[i] == 0) continue;

            uint256 hfBefore = s.pool().getHealthFactor(s.getUser(i));

            if (hfBefore < unrecoverableThreshold) continue;

            vm.startPrank(s.liquidator());
            try s.pool().liquidate(s.getUser(i), tokens[i], 0, shares[i], address(this)) {
                strategyData.counters.liquidate++;
                console.log(
                    unicode"✅ LIQUIDATED",
                    i,
                    hfBefore / 1e16,
                    s.pool().getHealthFactor(s.getUser(i)) / 1e16
                );
            } catch (bytes memory reason) {
                console.logBytes(reason);
                console.log(unicode"❌ NOT LIQUIDATED", i);
            }
        }
    }

    function withdraw(uint256 ui, uint256 ti, uint256 withdrawAmount) public hook(ui) {
        ti = s.boundUint256(ti);

        address user = s.getUser(ui);

        uint256 maxWithdrawAmount;
        uint256 tokensToCheckLeft = s.pool().collateralTokens().length;

        do {
            (maxWithdrawAmount,) = s.poolDataProvider().maxWithdraw(user, s.getCollaterals(++ti));
        } while (maxWithdrawAmount == 0 && --tokensToCheckLeft > 0);

        uint256 minWithdraw = maxWithdrawAmount > WAD ? WAD : maxWithdrawAmount;
        withdrawAmount = _bound(withdrawAmount, minWithdraw, maxWithdrawAmount);

        vm.assume(withdrawAmount > 0);
        vm.startPrank(user);
        s.pool().withdraw(s.getCollaterals(ti), withdrawAmount, user);
        strategyData.counters.withdraw++;
        strategyData.cumulativeAmount.withdraw +=
            withdrawAmount * s.historicalOracle().getPrice(s.getCollaterals(ti)) / 1e8;
    }

    function borrow(uint256 ui, uint256 borrowAmount) public hook(ui) {
        address user = s.getUser(ui);

        uint256 maxBorrow = s.poolDataProvider().maxXUSDBorrow(user);
        uint256 minBorrow = maxBorrow > WAD ? WAD : maxBorrow * 999 / 1000;
        borrowAmount = _bound(borrowAmount, minBorrow, maxBorrow);

        vm.assume(borrowAmount > 0);
        vm.startPrank(user);
        s.pool().borrow(borrowAmount, type(uint256).max, user);
        strategyData.counters.borrow++;
        strategyData.cumulativeAmount.borrow += borrowAmount;
    }

    function supply(uint256 ui, uint256 ti, uint256 supplyAmount) public hook(ui) {
        address user = s.getUser(ui);
        address token = s.getCollaterals(ti);

        uint256 balance = ERC20Token(token).balanceOf(user);
        uint256 minSupply = balance > WAD ? WAD : balance;
        supplyAmount = _bound(supplyAmount, minSupply, balance);

        vm.assume(s.pool().getHealthFactor(user) < 4 * s.pool().WAD());

        vm.assume(supplyAmount > 0);
        vm.startPrank(user);
        s.pool().supply(token, supplyAmount);
        strategyData.counters.supply++;
        strategyData.cumulativeAmount.supply +=
            supplyAmount * s.historicalOracle().getPrice(token) / 1e8;
    }

    function repay(uint256 ui, uint256 repayAmount) public hook(ui) {
        address user = s.getUser(ui);

        uint256 balance = s.xusd().balanceOf(user);
        uint256 maxRepay = s.poolDataProvider().totalXUSDDebt(user);
        maxRepay = maxRepay > balance ? balance : maxRepay;
        uint256 minRepay = maxRepay > WAD ? WAD : maxRepay;
        repayAmount = _bound(repayAmount, minRepay, maxRepay);

        uint256 repaySharesAmount = s.pool().convertToShares(repayAmount) - 1;

        vm.assume(repaySharesAmount > 0);
        vm.startPrank(user);
        s.pool().repay(repaySharesAmount, type(uint256).max);
        strategyData.counters.repay++;
        strategyData.cumulativeAmount.repay +=
            repayAmount * s.historicalOracle().getPrice(address(s.xusd())) / 1e8;
    }

    function swap(
        uint256 userIndex,
        uint256 synthInIndex,
        uint256 synthOutIndex,
        uint256 amountEntropy
    ) public hook(userIndex) {
        synthInIndex = s.boundUint256(synthInIndex);
        synthOutIndex = s.boundUint256(synthOutIndex);

        address user = s.getUser(userIndex);

        address[] memory synths = s.exchanger().synths();

        uint256 swapAmount;
        uint256 synthToCheckLeft = synths.length;

        do {
            swapAmount = _bound(
                amountEntropy, 0, ERC20Token(synths[++synthInIndex % synths.length]).balanceOf(user)
            );
        } while (swapAmount == 0 && --synthToCheckLeft > 1);

        vm.assume(swapAmount > 0);

        address synthIn = s.getSynth(synthInIndex);
        address synthOut = s.getSynth(synthOutIndex);

        if (synthIn == synthOut) synthOut = s.getSynth(synthOutIndex + 1);

        vm.assume(swapAmount > 1e4);

        vm.startPrank(user);
        s.exchanger().swap{value: s.exchanger().getFinishSwapFee()}(
            synthIn, synthOut, swapAmount, 0, user
        );
        s.exchanger().finishSwap(user, synthOut, user);
        strategyData.counters.swap++;
        strategyData.cumulativeAmount.swap +=
            swapAmount * s.historicalOracle().getPrice(synthIn) / 1e8;
    }

    function swap2(
        uint256 userIndex,
        uint256 synthInIndex,
        uint256 synthOutIndex,
        uint256 amountEntropy
    ) public {
        swap(userIndex, synthInIndex, synthOutIndex, amountEntropy);
    }

    function swap3(
        uint256 userIndex,
        uint256 synthInIndex,
        uint256 synthOutIndex,
        uint256 amountEntropy
    ) public {
        swap(userIndex, synthInIndex, synthOutIndex, amountEntropy);
    }

    /* ======== HELPERS ======== */

    function _setUpUser(uint256 index) internal {
        address user = s.getUser(index);
        index = uint8(index % s.USER_COUNT());

        if (user.balance > 1 ether) return;

        vm.deal(user, 10000 ether * (index + 1));

        vm.startPrank(user);

        s.usdc().mint(user, uint256(500_000 ether) * (index + 1));
        s.wbtc().mint(user, uint256(5 ether) * (index + 1));
        s.weth().deposit{value: uint256(50 ether) * (index + 1)}();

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

    modifier hook(uint256 index) {
        strategyData.cumulativeCollateralTVL += s.calculateCollateralTVL();
        strategyData.cumulativeSyntheticAssetsTVL += s.calculateSyntheticAssetsTVL();

        _setUpUser(index);

        uint256 ppsBefore = s.pool().pricePerShare();

        _;

        uint256 ppsAfter = s.pool().pricePerShare();

        if (ppsAfter > ppsBefore) strategyData.cumulativePricePerShareDelta += ppsAfter - ppsBefore;
        else strategyData.cumulativePricePerShareDelta += ppsBefore - ppsAfter;
    }
    /* ======== ACTION DISPATCHER (NEW) ======== */

    // /// @notice The fuzzer will only call this function.
    function executeAction(
        uint256 entropy1,
        uint256 entropy2,
        uint256 entropy3,
        uint256 entropy4,
        uint256 entropy5
    ) public {
        uint256 action = entropy1 % 8;
        if (action == 0) {
            supply(entropy2, entropy3, entropy4);
        } else if (action == 1) {
            withdraw(entropy2, entropy3, entropy4);
        } else if (action == 2) {
            borrow(entropy2, entropy3);
        } else if (action == 3) {
            repay(entropy2, entropy3);
        } else if (action == 4) {
            skipTime(entropy2);
        } else if (action == 5) {
            swap(entropy2, entropy3, entropy4, entropy5);
        } else if (action == 6) {
            swap2(entropy2, entropy3, entropy4, entropy5);
        } else if (action == 7) {
            swap3(entropy2, entropy3, entropy4, entropy5);
        }
    }
}
