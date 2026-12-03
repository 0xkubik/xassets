// SPDX-License-Identifier: SEE LICENSE IN LICENSE
pragma solidity ^0.8.20;

import "test/TestUtils.sol";

import {Pool} from "src/Pool.sol";
import {Provider} from "src/Provider.sol";
import {DebtShares} from "src/DebtShares.sol";
import {HistoricalOracle} from "./HistoricalOracle.sol";

import {Exchanger} from "src/platforms/synths/Exchanger.sol";
import {Synth} from "src/platforms/synths/Synth.sol";

import {PoolDataProvider} from "src/misc/PoolDataProvider.sol";

import {CalculationsInitParams} from "src/modules/pool/_Calculations.sol";

import {Deploy, ERC1967Proxy} from "script/Deploy/Deploy.sol";

import {WETH} from "test/mock/WETH.sol";
import {ERC20Token, USDC} from "test/mock/ERC20Token.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import "./DataTypes.sol";

contract Setup1 is TestUtils, Deploy {
    Pool public pool;
    Provider public provider;
    Exchanger public exchanger;
    DebtShares public debtShares;
    PoolDataProvider public poolDataProvider;
    HistoricalOracle public historicalOracle;

    Synth public xusd;

    USDC public usdc;
    WETH public weth;
    ERC20Token public wbtc;
    ERC20Token public sol;

    /// @dev Target assets: oracle symbol, synth name and ticker. The price series come from
    ///      oracle-data/prices_5y.json (see scripts/build_prices.py).
    string[8] internal SYNTH_SYMBOLS = ["xau", "xag", "gas", "sugar", "spy", "aapl", "msft", "tsla"];
    string[8] internal SYNTH_NAMES =
        ["Gold", "Silver", "Natural Gas", "Sugar", "S&P 500 ETF", "Apple", "Microsoft", "Tesla"];
    string[8] internal SYNTH_TICKERS = ["XAU", "XAG", "GAS", "SUGAR", "SPY", "AAPL", "MSFT", "TSLA"];

    /// @dev xUSD first, then the target assets in SYNTH_SYMBOLS order.
    Synth[] public synthList;

    /// @dev Start of the price window: 2020-11-01 00:00 UTC.
    uint256 public constant START_TIMESTAMP = 1604188800;

    Synth private _synthImplementation;

    CalculationsInitParams public params;
    uint256 public swapFee = type(uint256).max;
    uint256 public rewarderFee = type(uint256).max;
    uint256 public burntAtSwap = type(uint256).max;

    /* ======== CONSTANTS ======== */

    address[] public users = getUsers();
    address public immutable user0;
    uint256 public immutable USER_COUNT = 100;
    address public immutable liquidator;
    address public immutable feeReceiver;

    constructor(string memory _name) {
        uint256 entropy = uint256(keccak256(abi.encode(_name)));

        user0 = address(uint160(entropy));
        liquidator = address(uint160(entropy) << 40);
        feeReceiver = address(uint160(entropy) << 41);
    }

    function _setUp() internal override {
        vm.roll(300000000);
        vm.warp(START_TIMESTAMP);

        usdc = new USDC();
        weth = new WETH();
        wbtc = new ERC20Token("Wrapped BTC", "WBTC");
        sol = new ERC20Token("Solana", "SOL");

        provider = _deployProvider(address(this));
        exchanger = _deployExchanger(address(provider), swapFee, rewarderFee, burntAtSwap, 0);
        debtShares = _deployDebtShares(address(provider), "xAssets debt shares", "xDS");
        pool = _deployPool(address(provider), address(weth), address(debtShares), params);
        poolDataProvider = _deployPoolDataProvider(address(provider));
        historicalOracle = new HistoricalOracle();

        historicalOracle.primeCacheForSymbol("wbtc");
        historicalOracle.primeCacheForSymbol("weth");
        historicalOracle.primeCacheForSymbol("sol");
        for (uint256 i = 0; i < SYNTH_SYMBOLS.length; i++) {
            historicalOracle.primeCacheForSymbol(SYNTH_SYMBOLS[i]);
        }

        provider.setExchanger(address(exchanger));
        provider.setPool(address(pool));
        provider.setOracle(address(historicalOracle));

        xusd = _deployXUSD(address(provider), "XUSD", "XUSD");

        synthList.push(xusd);

        _synthImplementation = new Synth();
        historicalOracle.setXUSDAndUSDCAddresses(address(xusd), address(usdc));
        historicalOracle.setAssetAddresses("wbtc", address(wbtc));
        historicalOracle.setAssetAddresses("weth", address(weth));
        historicalOracle.setAssetAddresses("sol", address(sol));

        for (uint256 i = 0; i < SYNTH_SYMBOLS.length; i++) {
            Synth synth = _createSynth(
                address(_synthImplementation), address(provider), SYNTH_NAMES[i], SYNTH_TICKERS[i]
            );
            synthList.push(synth);
            historicalOracle.setAssetAddresses(SYNTH_SYMBOLS[i], address(synth));
        }

        historicalOracle.updateCurrentPrices();

        pool.addCollateralToken(address(wbtc));
        pool.addCollateralToken(address(weth));
        pool.addCollateralToken(address(sol));

        pool.setFeeReceiver(feeReceiver);

        pool.setCooldownPeriod(0);

        debtShares.addRewardToken(address(xusd));

        _labels();
    }

    function getUser(uint256 index) public view returns (address) {
        return address(uint160(user0) + uint160(index % USER_COUNT));
    }

    function getUsers() public view returns (address[] memory _users) {
        _users = new address[](USER_COUNT);

        for (uint256 i = 0; i < USER_COUNT; i++) {
            _users[i] = getUser(i);
        }
    }

    /// @dev Collateral is volatile only (WBTC, WETH, SOL): a stable collateral would hide the price risk.
    function getCollaterals(uint256 index) public view returns (address) {
        index = uint256(_bound(index, 0, 2));

        return index == 0 ? address(wbtc) : index == 1 ? address(weth) : address(sol);
    }

    /// @dev Each borrower holds one kind of collateral: half of them BTC, 30% ETH, 20% SOL.
    function collateralKind(uint256 userIndex) public view returns (uint256) {
        uint256 i = userIndex % USER_COUNT;
        if (i < 50) return 0;
        if (i < 80) return 1;
        return 2;
    }

    function collateralOf(uint256 userIndex) public view returns (address) {
        return getCollaterals(collateralKind(userIndex));
    }

    function synthCount() public view returns (uint256) {
        return synthList.length;
    }

    /// @dev Index 0 is xUSD, then the target assets.
    function getSynth(uint256 index) public view returns (address) {
        index = uint256(_bound(index, 0, synthList.length - 1));
        return address(synthList[index]);
    }

    function setParams(
        CalculationsInitParams memory _params,
        uint256 _swapFee,
        uint256 _rewarderFee,
        uint256 _burntAtSwap
    ) public {
        params = _params;
        swapFee = _swapFee;
        rewarderFee = _rewarderFee;
        burntAtSwap = _burntAtSwap;
    }

    function _labels() internal {
        vm.label(address(usdc), "USDC");
        vm.label(address(wbtc), "WBTC");
        vm.label(address(weth), "WETH");
        vm.label(address(sol), "SOL");

        vm.label(address(provider), "Provider");
        vm.label(address(exchanger), "Exchanger");
        vm.label(address(debtShares), "Debt Shares");
        vm.label(address(pool), "Pool");
        vm.label(address(poolDataProvider), "Pool Data Provider");
        vm.label(address(historicalOracle), "Historical Oracle");
        vm.label(address(xusd), "XUSD");

        for (uint256 i = 0; i < SYNTH_TICKERS.length; i++) {
            vm.label(address(synthList[i + 1]), SYNTH_TICKERS[i]);
        }

        vm.label(address(this), "THIS");
    }

    function boundUint256(uint256 input) public pure returns (uint256) {
        return _bound(input, type(uint8).max, type(uint248).max);
    }

    receive() external payable {}
}
