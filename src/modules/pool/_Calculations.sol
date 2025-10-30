// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import {State} from "./_State.sol";

import {IOracleAdapter} from "src/interface/IOracleAdapter.sol";
import {IPlatform} from "src/interface/platforms/IPlatform.sol";
import {IDebtShares} from "src/interface/IDebtShares.sol";

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

struct CalculationsInitParams {
    uint32 collateralRatio;
    uint32 liquidationRatio;
    uint32 liquidationPenaltyPercentagePoint;
    uint32 liquidationBonusPercentagePoint;
    uint32 loanFee;
    uint32 stabilityFee;
    uint32 cooldownPeriod;
}

abstract contract Calculations is State {
    function __Calculations_init(
        address _feeReceiver,
        address _debtShares,
        CalculationsInitParams memory params
    )
        internal
        onlyInitializing
        noZeroAddress(_feeReceiver)
        noZeroAddress(_debtShares)
        validInterface(_debtShares, type(IDebtShares).interfaceId)
        lessThanPrecision(params.loanFee)
        lessThanPrecision(params.stabilityFee)
        greaterThanPrecision(params.collateralRatio)
        greaterThanPrecision(params.liquidationRatio)
        validateLiquidationHealthFactorThreshold(
            params.liquidationRatio,
            params.liquidationBonusPercentagePoint,
            params.liquidationPenaltyPercentagePoint
        )
    {
        ratioAdjustments["collateral"] = RatioAdjustment({
            targetRatio: params.collateralRatio,
            startRatio: 0,
            startTime: 0,
            duration: 0
        });

        ratioAdjustments["liquidation"] = RatioAdjustment({
            targetRatio: params.liquidationRatio,
            startRatio: 0,
            startTime: 0,
            duration: 0
        });

        stabilityFee = params.stabilityFee;
        loanFee = params.loanFee;
        cooldownPeriod = params.cooldownPeriod;
        liquidationPenaltyPercentagePoint = params.liquidationPenaltyPercentagePoint;
        liquidationBonusPercentagePoint = params.liquidationBonusPercentagePoint;

        feeReceiver = _feeReceiver;
        debtShares = IDebtShares(_debtShares);
    }

    function calculateHealthFactor(CollateralData[] memory collateralData, uint256 shares)
        public
        view
        returns (uint256 hf)
    {
        if (shares == 0) return type(uint256).max;

        uint256 totalUsdCollateralValue = totalPositionCollateralValue(collateralData);

        uint256 totalDebt = convertToAssets(shares);

        hf = Math.mulDiv(
            totalUsdCollateralValue, WAD, (totalDebt * getCurrentLiquidationRatio()) / PRECISION
        );
    }

    function totalPositionCollateralValue(CollateralData[] memory collaterals)
        public
        view
        returns (uint256 collateralValue)
    {
        for (uint256 i = 0; i < collaterals.length; i++) {
            collateralValue += calculateCollateralValue(collaterals[i].token, collaterals[i].amount);
        }
    }

    function liquidationHealthFactorThreshold() public view returns (uint256 hf) {
        hf = Math.mulDiv(
            PRECISION + liquidationBonusPercentagePoint + liquidationPenaltyPercentagePoint,
            WAD,
            getCurrentLiquidationRatio()
        );
    }

    function liquidationUnrecoverableHealthFactorThreshold() public view returns (uint256 hf) {
        hf = Math.mulDiv(PRECISION, WAD, getCurrentLiquidationRatio());
    }

    function calculateCollateralValue(address token, uint256 amount)
        public
        view
        returns (uint256 collateralValue)
    {
        IOracleAdapter oracle = provider().oracle();

        uint256 collateralAmount = (amount * WAD) / (10 ** IERC20Metadata(token).decimals());

        uint256 collateralPrice = oracle.getPrice(token);

        collateralValue = Math.mulDiv(collateralAmount, collateralPrice, oracle.precision());
    }

    function totalFundsOnPlatforms() public view returns (uint256 tf) {
        IPlatform[] memory platforms = provider().platforms();

        for (uint256 i = 0; i < platforms.length; i++) {
            tf += platforms[i].totalFunds();
        }
    }

    function pricePerShare() public view returns (uint256 pps) {
        uint256 tf = totalFundsOnPlatforms();
        uint256 ts = debtShares.totalSupply();

        if (tf == 0 || ts == 0) return WAD;

        pps = Math.mulDiv(tf, WAD, ts);
    }

    function getMinHealthFactorForBorrow() public view returns (uint256 hf) {
        hf = Math.mulDiv(getCurrentCollateralRatio(), WAD, getCurrentLiquidationRatio());
    }

    function convertToAssets(uint256 shares) public view returns (uint256 assets) {
        assets = convertToAssets(shares, pricePerShare(), Math.Rounding.Floor);
    }

    function convertToAssets(uint256 shares, uint256 pps) public view returns (uint256 assets) {
        assets = convertToAssets(shares, pps, Math.Rounding.Floor);
    }

    function convertToAssets(uint256 shares, uint256 pps, Math.Rounding rounding)
        public
        view
        returns (uint256 assets)
    {
        assets = Math.mulDiv(shares, pps * 10 ** provider().xusd().decimals(), WAD * WAD, rounding);
    }

    function convertToShares(uint256 assets) public view returns (uint256 shares) {
        shares = convertToShares(assets, pricePerShare(), Math.Rounding.Floor);
    }

    function convertToShares(uint256 assets, uint256 pps) public view returns (uint256 shares) {
        shares = convertToShares(assets, pps, Math.Rounding.Floor);
    }

    function convertToShares(uint256 assets, uint256 pps, Math.Rounding rounding)
        public
        view
        returns (uint256 shares)
    {
        shares = Math.mulDiv(assets, WAD * WAD, pps * 10 ** provider().xusd().decimals(), rounding);
    }

    function calculateDeductionsWhileLiquidation(
        address collateralToken,
        uint256 xusdAmount,
        uint256 hf
    ) public view returns (uint256 base, uint256 bonus, uint256 penalty) {
        uint256 tokenDecimalsDelta =
            10 ** (provider().xusd().decimals() - IERC20Metadata(collateralToken).decimals());

        IOracleAdapter oracle = provider().oracle();

        uint256 collateralPrice = oracle.getPrice(collateralToken);
        uint256 oraclePrecision = oracle.precision();

        // amount in collateral token, equivalent to amountXUSDToRepay
        base = Math.mulDiv(xusdAmount, oraclePrecision, collateralPrice) / tokenDecimalsDelta;

        if (hf < liquidationHealthFactorThreshold()) return (base, 0, 0);

        // bonus for liquidator in collateral token
        bonus = Math.mulDiv(base, liquidationBonusPercentagePoint, PRECISION);

        // penalty to platform due liquidation in collateral token
        penalty = Math.mulDiv(base, liquidationPenaltyPercentagePoint, PRECISION);
    }

    function calculateStabilityFee(address positionOwner)
        public
        view
        returns (uint256 stabilityFeeShares)
    {
        Position storage position = _positions[positionOwner];

        // 0 is possible for empty user's position
        if (
            position.lastChargedFeeTimestamp == block.timestamp || position.lastBorrowTimestamp == 0
        ) return 0;

        uint256 passedTime = block.timestamp - position.lastChargedFeeTimestamp;

        // userDebtShares * stabilityFee * passedTime / (1 year * PRECISION)
        stabilityFeeShares = Math.mulDiv(
            debtShares.balanceOf(positionOwner), stabilityFee * passedTime, 365 days * PRECISION
        );
    }

    function getCurrentCollateralRatio() public view returns (uint32) {
        return uint32(_getCurrentRatio("collateral"));
    }

    function getCurrentLiquidationRatio() public view returns (uint32) {
        return uint32(_getCurrentRatio("liquidation"));
    }

    function _getCurrentRatio(bytes32 key) internal view returns (uint256) {
        RatioAdjustment memory adjustment = ratioAdjustments[key];
        if (block.timestamp >= adjustment.startTime + adjustment.duration) {
            return adjustment.targetRatio;
        }
        uint256 elapsed = block.timestamp - adjustment.startTime;
        uint256 ratioDiff;
        if (adjustment.targetRatio > adjustment.startRatio) {
            ratioDiff = uint256(adjustment.targetRatio) - uint256(adjustment.startRatio);
            return uint256(adjustment.startRatio)
                + Math.mulDiv(ratioDiff, elapsed, adjustment.duration);
        } else {
            ratioDiff = uint256(adjustment.startRatio) - uint256(adjustment.targetRatio);
            return uint256(adjustment.startRatio)
                - Math.mulDiv(ratioDiff, elapsed, adjustment.duration);
        }
    }

    modifier validateLiquidationHealthFactorThreshold(
        uint32 liquidationRatio,
        uint32 bonusPercentagePoint,
        uint32 penaltyPercentagePoint
    ) {
        _;

        uint256 hfThreshold = Math.mulDiv(
            PRECISION + bonusPercentagePoint + penaltyPercentagePoint, PRECISION, liquidationRatio
        );

        if (hfThreshold > PRECISION) revert HealthFactorThresholdTooHigh(hfThreshold);
    }
}
