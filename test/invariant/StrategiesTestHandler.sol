// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import "test/invariant/utils/Setup1.sol";

contract StrategiesTestHandler is Test {
    uint256 public constant WAD = 1e18;

    Setup1 public s;

    Tick[] ticks;
    Summary summary;

    /// @dev First failed actions with their revert data, to explain reverts in the report.
    Failure[] failures;
    Failure[] liquidationFailures;
    uint256 public constant MAX_FAILURES = 40;

    uint256 time;

    /// @dev Length of one simulation step and the end of the price window; set via STEP_DAYS / END_TS.
    uint256 public immutable stepSeconds;
    uint256 public immutable endTimestamp;

    /// @dev Active borrowers (RELEVER=1, default) borrow back up to R_F at every step once their
    ///      position has risen RELEVER_FROM = 10% above R_F; passive ones (RELEVER=0) never do.
    bool public immutable relever;
    uint256 public constant RELEVER_FROM_PCT = 110;

    constructor(StrategyParams memory _targetStrategy) {
        stepSeconds = vm.envOr("STEP_DAYS", uint256(5)) * 1 days;
        // 2025-11-01 00:00 UTC, the last day of oracle-data/prices_5y.json
        endTimestamp = vm.envOr("END_TS", uint256(1761955200));
        relever = vm.envOr("RELEVER", uint256(1)) == 1;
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
        // The liquidator holds no synthetic dollars of its own: it buys them from users before each
        // liquidation (see _buyXusd), so the burnt dollars always come out of the existing supply.
        // Swapping a bought target asset back to xUSD needs an approval for the exchanger.
        vm.startPrank(liquidator);
        for (uint256 i = 0; i < s.synthCount(); i++) {
            ERC20Token(s.getSynth(i)).approve(address(s.exchanger()), type(uint256).max);
        }
        vm.stopPrank();

        time = block.timestamp;
    }

    function getSummary() public view returns (Summary memory) {
        return summary;
    }

    function getTicks() public view returns (Tick[] memory) {
        return ticks;
    }

    function getFailures() public view returns (Failure[] memory) {
        return failures;
    }

    function getLiquidationFailures() public view returns (Failure[] memory) {
        return liquidationFailures;
    }

    function incrementGlobalCounter() public {
        summary.counters.globalCounter++;
    }

    /* ======== ACTIONS (now internal) ======== */

    function skipTime(uint256) public hook(0) returns (bool) {
        if (block.timestamp + stepSeconds >= endTimestamp) return false;
        skip(stepSeconds);
        s.historicalOracle().updateCurrentPrices();
        summary.counters.succeeded.skipTime++;

        (address[] memory tokens, uint256[] memory shares) =
            s.poolDataProvider().findLiquidationOpportunity(s.getUsers());

        uint256 unrecoverableThreshold = s.pool().liquidationUnrecoverableHealthFactorThreshold();

        uint256 liquidations;
        uint256 liquidatedDebt;
        uint256 liquidatedCollateral;
        uint256[3] memory liquidationsByKind;

        for (uint256 i = 0; i < s.USER_COUNT(); i++) {
            if (shares[i] == 0) continue;

            address user = s.getUser(i);

            // below C/D = 1 the collateral no longer covers the debt: such a position is not liquidated
            try s.pool().getHealthFactor(user) returns (uint256 hf) {
                if (hf < unrecoverableThreshold) continue;
            } catch {
                continue;
            }

            uint256 debtBefore = s.poolDataProvider().totalXUSDDebt(user);
            uint256 collateralBefore = _positionCollateral(user);

            // repay at most what the liquidator could buy on the market
            uint256 sharesToLiquidate = shares[i];
            uint256 needed = s.pool().convertToAssets(sharesToLiquidate) + 1;
            uint256 bought = _buyXusd(needed);
            if (bought < needed) {
                uint256 affordable = s.pool().convertToShares(bought);
                if (affordable <= 1) continue;
                sharesToLiquidate = affordable - 1;
            }

            vm.startPrank(s.liquidator());
            try s.pool().liquidate(user, tokens[i], 0, sharesToLiquidate, address(this)) {
                summary.counters.succeeded.liquidate++;
                liquidations++;
                liquidationsByKind[s.collateralKind(i)]++;
                liquidatedDebt += debtBefore - _positionDebt(user);
                liquidatedCollateral += collateralBefore - _positionCollateral(user);
            } catch (bytes memory reason) {
                summary.counters.failed.liquidate++;
                if (liquidationFailures.length < MAX_FAILURES) {
                    liquidationFailures.push(Failure(i, block.timestamp, reason));
                }
            }
            vm.stopPrank();
        }

        uint256 releveraged = relever ? _relever() : 0;

        ZoneStats memory z = zoneStats();

        ticks.push(
            Tick({
                timestamp: block.timestamp,
                pps: s.pool().pricePerShare(),
                collateralTVL: calculateCollateralTVL(),
                syntheticAssetsTVL: calculateSyntheticAssetsTVL(),
                positionsFree: z.free,
                positionsBuffer: z.buffer,
                positionsLiquidation: z.liquidation,
                positionsUnbacked: z.unbacked,
                positionsUnreadable: z.unreadable,
                liquidations: liquidations,
                liquidatedDebt: liquidatedDebt,
                liquidatedCollateral: liquidatedCollateral,
                medianCD: z.medianCD,
                minCD: z.minCD,
                totalDebt: z.debt,
                releveraged: releveraged,
                liquidationsBtc: liquidationsByKind[0],
                liquidationsEth: liquidationsByKind[1],
                liquidationsSol: liquidationsByKind[2],
                unbackedBtc: z.unbackedByKind[0],
                unbackedEth: z.unbackedByKind[1],
                unbackedSol: z.unbackedByKind[2]
            })
        );

        return true;
    }

    function withdraw(uint256 ui, uint256 ti, uint256 withdrawAmount)
        public
        hook(ui)
        returns (bool)
    {
        ti; // each borrower withdraws its own kind of collateral
        address user = s.getUser(ui);
        address token = s.collateralOf(ui);

        (uint256 maxWithdrawAmount,) = s.poolDataProvider().maxWithdraw(user, token);

        uint256 minWithdraw = maxWithdrawAmount > WAD ? WAD : maxWithdrawAmount;
        withdrawAmount = _bound(withdrawAmount, minWithdraw, maxWithdrawAmount);

        if (withdrawAmount == 0) return false;

        vm.startPrank(user);
        s.pool().withdraw(token, withdrawAmount, user);
        summary.counters.succeeded.withdraw++;
        summary.counters.cumulativeAmount.withdraw += withdrawAmount
            * s.historicalOracle().getPrice(token) / 1e8;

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
        ti; // each borrower supplies its own kind of collateral
        address user = s.getUser(ui);
        address token = s.collateralOf(ui);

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

        // a user who sold its synthetic dollars has nothing to repay with: a skip, not a failure
        uint256 repayShares = s.pool().convertToShares(repayAmount);
        if (repayShares <= 1) return false;
        uint256 repaySharesAmount = repayShares - 1;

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

        vm.warp(time);

        _;

        time = block.timestamp;
    }

    struct ZoneStats {
        uint256 free;
        uint256 buffer;
        uint256 liquidation;
        uint256 unbacked;
        uint256 unreadable;
        uint256 medianCD;
        uint256 minCD;
        uint256 debt;
        uint256[3] unbackedByKind;
    }

    /// @notice Positions by zone of C/D. The pool reports HF = (C/D) / R_L, so the zone bounds are
    ///         HF = R_F/R_L (free), HF = 1 (liquidation threshold) and HF = 1/R_L (C = D).
    ///         Debt left after the whole collateral was taken counts as unbacked with C/D = 0.
    function zoneStats() public view returns (ZoneStats memory z) {
        uint256 freeFrom = s.pool().getMinHealthFactorForBorrow();
        uint256 unbackedBelow = s.pool().liquidationUnrecoverableHealthFactorThreshold();
        uint256 lr = s.pool().getCurrentLiquidationRatio();

        uint256[] memory cds = new uint256[](s.USER_COUNT());
        uint256 n;

        for (uint256 i = 0; i < s.USER_COUNT(); i++) {
            address user = s.getUser(i);
            uint256 shares = s.debtShares().balanceOf(user);
            bool hasDebt = shares > 0;
            if (hasDebt) z.debt += s.pool().convertToAssets(shares);

            if (!s.pool().isPositionExist(user)) {
                if (hasDebt) {
                    z.unbacked++;
                    z.unbackedByKind[s.collateralKind(i)]++;
                    cds[n++] = 0;
                }
                continue;
            }
            if (!hasDebt) continue;

            uint256 hf;
            try s.pool().getHealthFactor(user) returns (uint256 _hf) {
                hf = _hf;
            } catch {
                z.unreadable++;
                continue;
            }

            if (hf >= freeFrom) z.free++;
            else if (hf >= WAD) z.buffer++;
            else if (hf >= unbackedBelow) z.liquidation++;
            else {
                z.unbacked++;
                z.unbackedByKind[s.collateralKind(i)]++;
            }

            cds[n++] = hf > type(uint256).max / lr ? type(uint256).max : hf * lr / 1e4;
        }

        if (n == 0) return z;
        _sort(cds, n);
        z.minCD = cds[0];
        z.medianCD = cds[n / 2];
    }

    /// @notice Every position at least RELEVER_FROM_PCT% of R_F borrows the maximum again, back to
    ///         C/D = R_F: borrowers keep their loans at the limit, so price falls move positions into
    ///         the buffer zone. Returns the number of positions that borrowed.
    function _relever() internal returns (uint256 n) {
        uint256 from = s.pool().getMinHealthFactorForBorrow() * RELEVER_FROM_PCT / 100;

        for (uint256 i = 0; i < s.USER_COUNT(); i++) {
            address user = s.getUser(i);
            if (!s.pool().isPositionExist(user)) continue;

            try s.pool().getHealthFactor(user) returns (uint256 hf) {
                if (hf < from) continue;
            } catch {
                continue;
            }

            uint256 amount = s.poolDataProvider().maxXUSDBorrow(user) * 999 / 1000;
            if (amount < WAD) continue;

            vm.startPrank(user);
            try s.pool().borrow(amount, type(uint256).max, user) {
                n++;
            } catch {}
            vm.stopPrank();
        }
    }

    function _sort(uint256[] memory a, uint256 n) internal pure {
        for (uint256 i = 1; i < n; i++) {
            uint256 v = a[i];
            uint256 j = i;
            while (j > 0 && a[j - 1] > v) {
                a[j] = a[j - 1];
                j--;
            }
            a[j] = v;
        }
    }

    /// @notice The liquidator buys synthetic dollars with USDC outside the platform, until `amount`
    ///         is on its balance. It first buys from holders who still have xUSD. Holders swap
    ///         almost all of it into target assets, so when that runs out the liquidator buys a
    ///         target asset from its holders and swaps it back to xUSD through the exchanger —
    ///         the platform's own market. Neither route creates a synthetic asset: xUSD changes
    ///         hands, or a target asset is exchanged for it.
    function _buyXusd(uint256 amount) internal returns (uint256 have) {
        address liquidator = s.liquidator();
        have = s.xusd().balanceOf(liquidator);

        for (uint256 i = 0; i < s.USER_COUNT() && have < amount; i++) {
            address seller = s.getUser(i);
            uint256 balance = s.xusd().balanceOf(seller);
            if (balance == 0) continue;

            uint256 take = balance < amount - have ? balance : amount - have;
            // startPrank, not prank: an action may have left a prank running, and only startPrank
            // may override it
            vm.startPrank(seller);
            s.xusd().transfer(liquidator, take);
            vm.stopPrank();
            s.usdc().mint(seller, take);
            have += take;
        }

        if (have >= amount) return have;

        // Target assets held by users, valued at oracle prices. The liquidator redeems them in
        // proportion to this basket, so buying xUSD does not shift the pool towards one asset.
        uint256 precision = s.historicalOracle().precision();
        uint256 synthCount = s.synthCount();
        uint256[] memory held = new uint256[](synthCount);
        uint256 totalHeld;

        for (uint256 k = 1; k < synthCount; k++) {
            address synth = s.getSynth(k);
            uint256 price = s.historicalOracle().getPrice(synth);
            for (uint256 i = 0; i < s.USER_COUNT(); i++) {
                held[k] += ERC20Token(synth).balanceOf(s.getUser(i));
            }
            held[k] = held[k] * price / precision;
            totalHeld += held[k];
        }

        if (totalHeld == 0) return have;
        uint256 need = amount - have;

        for (uint256 k = 1; k < synthCount && have < amount; k++) {
            if (held[k] == 0) continue;

            address synth = s.getSynth(k);
            uint256 price = s.historicalOracle().getPrice(synth);
            uint256 want = need * held[k] / totalHeld * precision / price + 1;

            for (uint256 i = 0; i < s.USER_COUNT() && want > 0; i++) {
                address seller = s.getUser(i);
                uint256 balance = ERC20Token(synth).balanceOf(seller);
                if (balance == 0) continue;

                uint256 take = balance < want ? balance : want;
                want -= take;

                vm.startPrank(seller);
                ERC20Token(synth).transfer(liquidator, take);
                vm.stopPrank();
                s.usdc().mint(seller, take * price / precision);

                vm.startPrank(liquidator);
                s.exchanger().swap{value: s.exchanger().getFinishSwapFee()}(
                    synth, address(s.xusd()), take, 0, liquidator
                );
                s.exchanger().finishSwap(liquidator, address(s.xusd()), liquidator);
                vm.stopPrank();

                have = s.xusd().balanceOf(liquidator);
            }
        }
    }

    function _positionDebt(address user) internal view returns (uint256) {
        if (!s.pool().isPositionExist(user)) return 0;
        return s.poolDataProvider().totalXUSDDebt(user);
    }

    function _positionCollateral(address user) internal view returns (uint256) {
        if (!s.pool().isPositionExist(user)) return 0;
        return s.pool().totalPositionCollateralValue(s.pool().getPosition(user).collaterals);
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
        s.sol().mint(user, uint256(12_500 ether) * (index + 1));

        s.usdc().approve(address(s.pool()), type(uint256).max);
        s.wbtc().approve(address(s.pool()), type(uint256).max);
        s.weth().approve(address(s.pool()), type(uint256).max);
        s.sol().approve(address(s.pool()), type(uint256).max);

        for (uint256 i = 0; i < s.synthCount(); i++) {
            ERC20Token(s.getSynth(i)).approve(address(s.exchanger()), type(uint256).max);
        }

        // half of the user's own kind of collateral, then the maximum loan: the position opens at
        // C/D = R_F, the case in which capital efficiency equals 1/R_F
        address collateral = s.collateralOf(index);
        s.pool().supply(collateral, ERC20Token(collateral).balanceOf(user) / 2);
        s.pool().borrow(
            s.poolDataProvider().maxXUSDBorrow(user) * 999 / 1000, type(uint256).max, user
        );

        vm.stopPrank();
    }

    function executeAction(
        uint256 entropy1,
        uint256 entropy2,
        uint256 entropy3,
        uint256 entropy4,
        uint256 entropy5
    ) public {
        // successes are counted inside the actions; here only the skipped ones
        uint256 action = entropy1 % 8;
        if (action == 0) {
            if (!supply(entropy2, entropy3, entropy4)) summary.counters.skipped.supply++;
        } else if (action == 1) {
            if (!withdraw(entropy2, entropy3, entropy4)) summary.counters.skipped.withdraw++;
        } else if (action == 2) {
            if (!borrow(entropy2, entropy3)) summary.counters.skipped.borrow++;
        } else if (action == 3) {
            if (!repay(entropy2, entropy3)) summary.counters.skipped.repay++;
        } else if (action == 4) {
            if (!skipTime(entropy2)) summary.counters.skipped.skipTime++;
        } else if (action == 5) {
            if (!swap(entropy2, entropy3, entropy4, entropy5)) summary.counters.skipped.swap++;
        } else if (action == 6) {
            if (!swap2(entropy2, entropy3, entropy4, entropy5)) summary.counters.skipped.swap++;
        } else if (action == 7) {
            if (!swap3(entropy2, entropy3, entropy4, entropy5)) summary.counters.skipped.swap++;
        }
    }

    function increaseFailedCounter(uint256 entropy1, bytes memory reason) public {
        uint256 action = entropy1 % 8;
        if (failures.length < MAX_FAILURES) failures.push(Failure(action, time, reason));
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
            catch (bytes memory reason) {
                handlers[i].increaseFailedCounter(entropy1, reason);
                // revert(string(reason));
                // console.logBytes(reason);
            }
        }
    }
}
