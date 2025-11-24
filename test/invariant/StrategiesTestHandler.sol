// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";

contract StrategiesTestHandler is Test {
    uint256 public constant WAD = 1e18;

    Setup1 public s;

    Tick[] ticks;
    Summary summary;

    uint256 time;

    constructor(StrategyParams memory _targetStrategy) {
        s = new Setup1(_targetStrategy.name);
        summary.strategyParams = _targetStrategy;
        s.setParams(
            _targetStrategy.params,
            _targetStrategy.swapFee,
            _targetStrategy.rewarderFee,
            _targetStrategy.burntAtSwap
        );
        s.setUp();

        address liquidator = s.liquidator();
        vm.deal(liquidator, 1000 ether);
        s.usdc().approve(address(s.pool()), type(uint256).max);
        deal(address(s.xusd()), liquidator, 1e50, false);

        console.log("start.block.timestamp", block.timestamp);

        time = block.timestamp;
    }

    function getSummary() public view returns (Summary memory) {
        return summary;
    }

    function getTicks() public view returns (Tick[] memory) {
        return ticks;
    }

    function incrementGlobalCounter() public {
        summary.counters.globalCounter++;
    }

    /* ======== ACTIONS (now internal) ======== */

    function skipTime(uint256 timeToSkip) public hook(0) returns (bool) {
        timeToSkip = 7 days;
        if (block.timestamp + timeToSkip >= 1761053957) return false;
        skip(timeToSkip);
        s.historicalOracle().updateCurrentPrices();
        summary.counters.succeeded.skipTime++;

        (address[] memory tokens, uint256[] memory shares) =
            s.poolDataProvider().findLiquidationOpportunity(s.getUsers());

        uint256 unrecoverableThreshold = s.pool().liquidationUnrecoverableHealthFactorThreshold();

        for (uint256 i = 0; i < s.USER_COUNT(); i++) {
            if (shares[i] == 0) continue;

            uint256 hfBefore = s.pool().getHealthFactor(s.getUser(i));

            if (hfBefore < unrecoverableThreshold) continue;

            vm.startPrank(s.liquidator());
            try s.pool().liquidate(s.getUser(i), tokens[i], 0, shares[i], address(this)) {
                summary.counters.succeeded.liquidate++;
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

        Tick memory tick = Tick({
            timestamp: block.timestamp,
            protocolRevenue: calculateProtocolRevenue(),
            liquidityProviderRevenue: calculateLiquidityProviderRevenue(),
            avgHF: calculateAvgHF(),
            pps: s.pool().pricePerShare(),
            syntheticAssetsTVL: calculateSyntheticAssetsTVL(),
            collateralTVL: calculateCollateralTVL()
        });

        ticks.push(tick);

        return true;
    }

    function withdraw(uint256 ui, uint256 ti, uint256 withdrawAmount)
        public
        hook(ui)
        returns (bool)
    {
        ti = s.boundUint256(ti);

        address user = s.getUser(ui);

        uint256 maxWithdrawAmount;
        uint256 tokensToCheckLeft = s.pool().collateralTokens().length;

        do {
            (maxWithdrawAmount,) = s.poolDataProvider().maxWithdraw(user, s.getCollaterals(++ti));
        } while (maxWithdrawAmount == 0 && --tokensToCheckLeft > 0);

        uint256 minWithdraw = maxWithdrawAmount > WAD ? WAD : maxWithdrawAmount;
        withdrawAmount = _bound(withdrawAmount, minWithdraw, maxWithdrawAmount);

        if (withdrawAmount == 0) return false;

        vm.startPrank(user);
        s.pool().withdraw(s.getCollaterals(ti), withdrawAmount, user);
        summary.counters.succeeded.withdraw++;
        summary.counters.cumulativeAmount.withdraw += withdrawAmount
            * s.historicalOracle().getPrice(s.getCollaterals(ti)) / 1e8;

        return true;
    }

    function borrow(uint256 ui, uint256 borrowAmount) public hook(ui) returns (bool) {
        address user = s.getUser(ui);

        uint256 maxBorrow = s.poolDataProvider().maxXUSDBorrow(user);
        uint256 minBorrow = maxBorrow > WAD ? WAD : maxBorrow * 999 / 1000;
        borrowAmount = _bound(borrowAmount, minBorrow, maxBorrow);

        if (borrowAmount == 0) return false;

        vm.startPrank(user);
        s.pool().borrow(borrowAmount, type(uint256).max, user);
        summary.counters.succeeded.borrow++;
        summary.counters.cumulativeAmount.borrow += borrowAmount;

        return true;
    }

    function supply(uint256 ui, uint256 ti, uint256 supplyAmount) public hook(ui) returns (bool) {
        address user = s.getUser(ui);
        address token = s.getCollaterals(ti);

        uint256 balance = ERC20Token(token).balanceOf(user);
        uint256 minSupply = balance > WAD ? WAD : balance;
        supplyAmount = _bound(supplyAmount, minSupply, balance);

        if (s.pool().getHealthFactor(user) >= 4 * s.pool().WAD()) return false;

        if (supplyAmount == 0) return false;

        vm.startPrank(user);
        s.pool().supply(token, supplyAmount);
        summary.counters.succeeded.supply++;
        summary.counters.cumulativeAmount.supply += supplyAmount
            * s.historicalOracle().getPrice(token) / 1e8;

        return true;
    }

    function repay(uint256 ui, uint256 repayAmount) public hook(ui) returns (bool) {
        address user = s.getUser(ui);

        uint256 balance = s.xusd().balanceOf(user);
        uint256 maxRepay = s.poolDataProvider().totalXUSDDebt(user);
        maxRepay = maxRepay > balance ? balance : maxRepay;
        uint256 minRepay = maxRepay > WAD ? WAD : maxRepay;
        repayAmount = _bound(repayAmount, minRepay, maxRepay);

        uint256 repaySharesAmount = s.pool().convertToShares(repayAmount) - 1;

        if (repaySharesAmount == 0) return false;

        vm.startPrank(user);
        s.pool().repay(repaySharesAmount, type(uint256).max);
        summary.counters.succeeded.repay++;
        summary.counters.cumulativeAmount.repay += repayAmount
            * s.historicalOracle().getPrice(address(s.xusd())) / 1e8;

        return true;
    }

    function swap(
        uint256 userIndex,
        uint256 synthInIndex,
        uint256 synthOutIndex,
        uint256 amountEntropy
    ) public hook(userIndex) returns (bool) {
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

        if (swapAmount == 0) return false;

        address synthIn = s.getSynth(synthInIndex);
        address synthOut = s.getSynth(synthOutIndex);

        if (synthIn == synthOut) synthOut = s.getSynth(synthOutIndex + 1);

        if (swapAmount < 1e4) return false;

        vm.startPrank(user);
        s.exchanger().swap{value: s.exchanger().getFinishSwapFee()}(
            synthIn, synthOut, swapAmount, 0, user
        );
        s.exchanger().finishSwap(user, synthOut, user);
        summary.counters.succeeded.swap++;
        summary.counters.cumulativeAmount.swap += swapAmount
            * s.historicalOracle().getPrice(synthIn) / 1e8;

        return true;
    }

    function swap2(
        uint256 userIndex,
        uint256 synthInIndex,
        uint256 synthOutIndex,
        uint256 amountEntropy
    ) public hook(userIndex) returns (bool) {
        return swap(userIndex, synthInIndex, synthOutIndex, amountEntropy);
    }

    function swap3(
        uint256 userIndex,
        uint256 synthInIndex,
        uint256 synthOutIndex,
        uint256 amountEntropy
    ) public returns (bool) {
        return swap(userIndex, synthInIndex, synthOutIndex, amountEntropy);
    }

    /* ======== MODIFIERS ======== */

    modifier hook(uint256 index) {
        _setUpUser(index);

        console.log("hook", block.timestamp, time);

        vm.warp(time);

        _;

        time = block.timestamp;

        console.log("after hook", block.timestamp, time);
    }

    function calculateAvgHF() public view returns (uint256 avgHF) {
        uint256 usersAccounted = 0;
        for (uint8 i = 0; i < s.USER_COUNT(); i++) {
            address user = s.getUser(i);
            if (!s.pool().isPositionExist(user)) continue;
            uint256 hf = s.pool().getHealthFactor(user);
            if (hf > 10 * WAD) continue;
            avgHF += hf;
            usersAccounted++;
        }
        if (usersAccounted == 0) return 0;
        avgHF /= usersAccounted;
    }

    function calculateLiquidityProviderRevenue()
        internal
        view
        returns (uint256 liquidityProviderRevenue)
    {
        uint256 burnAtSwapTotalAmount = summary.counters.cumulativeAmount.swap
            * summary.strategyParams.burntAtSwap / s.exchanger().PRECISION();

        liquidityProviderRevenue = burnAtSwapTotalAmount;

        address[] memory rewardTokens = s.debtShares().rewardTokens();
        for (uint8 i = 0; i < rewardTokens.length; i++) {
            uint256 rewardTokenBalance =
                ERC20Token(rewardTokens[i]).balanceOf(address(s.debtShares()));
            uint256 rewardTokenPrice = s.historicalOracle().getPrice(rewardTokens[i]);
            uint256 rewardTokenPrecision = 10 ** ERC20Token(rewardTokens[i]).decimals();
            liquidityProviderRevenue += Math.mulDiv(
                rewardTokenBalance,
                rewardTokenPrice * WAD,
                rewardTokenPrecision * s.historicalOracle().precision()
            );
        }
    }

    function calculateProtocolRevenue() internal view returns (uint256 protocolRevenue) {
        address feeReceiver = s.pool().feeReceiver();

        address[] memory synths = s.exchanger().synths();
        for (uint8 i = 0; i < synths.length; i++) {
            uint256 synthBalance = ERC20Token(synths[i]).balanceOf(feeReceiver);
            uint256 synthPrice = s.historicalOracle().getPrice(synths[i]);

            protocolRevenue += Math.mulDiv(
                synthBalance, synthPrice, s.historicalOracle().precision()
            );
        }

        address[] memory collateralTokens = s.pool().collateralTokens();
        for (uint8 i = 0; i < collateralTokens.length; i++) {
            uint256 collateralTokenBalance = ERC20Token(collateralTokens[i]).balanceOf(feeReceiver);
            uint256 collateralTokenPrice = s.historicalOracle().getPrice(collateralTokens[i]);

            protocolRevenue += Math.mulDiv(
                collateralTokenBalance, collateralTokenPrice, s.historicalOracle().precision()
            );
        }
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

    function executeAction(
        uint256 entropy1,
        uint256 entropy2,
        uint256 entropy3,
        uint256 entropy4,
        uint256 entropy5
    ) public {
        uint256 action = entropy1 % 8;
        if (action == 0) {
            if (supply(entropy2, entropy3, entropy4)) summary.counters.succeeded.supply++;
            else summary.counters.skipped.supply++;
        } else if (action == 1) {
            if (withdraw(entropy2, entropy3, entropy4)) summary.counters.succeeded.withdraw++;
            else summary.counters.skipped.withdraw++;
        } else if (action == 2) {
            if (borrow(entropy2, entropy3)) summary.counters.succeeded.borrow++;
            else summary.counters.skipped.borrow++;
        } else if (action == 3) {
            if (repay(entropy2, entropy3)) summary.counters.succeeded.repay++;
            else summary.counters.skipped.repay++;
        } else if (action == 4) {
            if (skipTime(entropy2)) summary.counters.succeeded.skipTime++;
            else summary.counters.skipped.skipTime++;
        } else if (action == 5) {
            if (swap(entropy2, entropy3, entropy4, entropy5)) summary.counters.succeeded.swap++;
            else summary.counters.skipped.swap++;
        } else if (action == 6) {
            if (swap2(entropy2, entropy3, entropy4, entropy5)) summary.counters.succeeded.swap++;
            else summary.counters.skipped.swap++;
        } else if (action == 7) {
            if (swap3(entropy2, entropy3, entropy4, entropy5)) summary.counters.succeeded.swap++;
            else summary.counters.skipped.swap++;
        }
    }

    function increaseFailedCounter(uint256 entropy1) public {
        uint256 action = entropy1 % 8;
        if (action == 0) summary.counters.failed.supply++;
        else if (action == 1) summary.counters.failed.withdraw++;
        else if (action == 2) summary.counters.failed.borrow++;
        else if (action == 3) summary.counters.failed.repay++;
        else if (action == 4) summary.counters.failed.skipTime++;
        else if (action == 5) summary.counters.failed.swap++;
        else if (action == 6) summary.counters.failed.swap++;
        else if (action == 7) summary.counters.failed.swap++;
    }
}

contract StrategiesTestCaller {
    StrategiesTestHandler[] public handlers;

    constructor(StrategiesTestHandler[] memory _handlers) {
        handlers = _handlers;
    }

    function call(
        uint256 entropy1,
        uint256 entropy2,
        uint256 entropy3,
        uint256 entropy4,
        uint256 entropy5
    ) public {
        for (uint8 i = 0; i < handlers.length; i++) {
            handlers[i].incrementGlobalCounter();
            try handlers[i].executeAction(entropy1, entropy2, entropy3, entropy4, entropy5) {}
            catch (bytes memory) {
                handlers[i].increaseFailedCounter(entropy1);
                // revert(string(reason));
                // console.logBytes(reason);
            }
        }
    }
}
