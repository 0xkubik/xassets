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
    Synth public msft;
    Synth public aapl;
    Synth public gold;

    USDC public usdc;
    WETH public weth;
    ERC20Token public wbtc;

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
        feeReceiver = address(uint160(entropy) << 40);
    }

    function _setUp() internal override {
        vm.roll(300000000);
        vm.warp(1604379600);

        usdc = new USDC();
        weth = new WETH();
        wbtc = new ERC20Token("Wrapped BTC", "WBTC");

        provider = _deployProvider(address(this));
        exchanger = _deployExchanger(address(provider), swapFee, rewarderFee, burntAtSwap, 0);
        debtShares = _deployDebtShares(address(provider), "xAssets debt shares", "xDS");
        pool = _deployPool(address(provider), address(weth), address(debtShares), params);
        poolDataProvider = _deployPoolDataProvider(address(provider));
        historicalOracle = new HistoricalOracle();

        string[] memory symbolsToPrime = new string[](5);
        symbolsToPrime[0] = "wbtc";
        symbolsToPrime[1] = "aapl";
        symbolsToPrime[2] = "msft";
        symbolsToPrime[3] = "weth";
        symbolsToPrime[4] = "xau";

        for (uint256 i = 0; i < symbolsToPrime.length; i++) {
            historicalOracle.primeCacheForSymbol(symbolsToPrime[i]);
        }

        provider.setExchanger(address(exchanger));
        provider.setPool(address(pool));
        provider.setOracle(address(historicalOracle));

        xusd = _deployXUSD(address(provider), "XUSD", "XUSD");

        _synthImplementation = new Synth();
        gold = _createSynth(address(_synthImplementation), address(provider), "Gold", "XAU");
        aapl = _createSynth(address(_synthImplementation), address(provider), "Apple", "AAPL");
        msft = _createSynth(address(_synthImplementation), address(provider), "Microsoft", "MSFT");

        historicalOracle.setXUSDAndUSDCAddresses(address(xusd), address(usdc));
        historicalOracle.setAssetAddresses("wbtc", address(wbtc));
        historicalOracle.setAssetAddresses("aapl", address(aapl));
        historicalOracle.setAssetAddresses("msft", address(msft));
        historicalOracle.setAssetAddresses("weth", address(weth));
        historicalOracle.setAssetAddresses("xau", address(gold));

        historicalOracle.updateCurrentPrices();

        pool.addCollateralToken(address(wbtc));
        pool.addCollateralToken(address(weth));
        pool.addCollateralToken(address(usdc));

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

    function getCollaterals(uint256 index) public view returns (address) {
        index = uint256(_bound(index, 0, 2));

        return index == 0 ? address(usdc) : index == 1 ? address(wbtc) : address(weth);
    }

    function getSynth(uint256 index) public view returns (address) {
        index = uint256(_bound(index, 0, 3));
        return index == 0
            ? address(xusd)
            : index == 1 ? address(gold) : index == 2 ? address(aapl) : address(msft);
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

        vm.label(address(provider), "Provider");
        vm.label(address(exchanger), "Exchanger");
        vm.label(address(debtShares), "Debt Shares");
        vm.label(address(pool), "Pool");
        vm.label(address(poolDataProvider), "Pool Data Provider");
        vm.label(address(historicalOracle), "Historical Oracle");
        vm.label(address(xusd), "XUSD");

        vm.label(address(gold), "XAU");
        vm.label(address(aapl), "AAPL");
        vm.label(address(msft), "MSFT");

        vm.label(address(this), "THIS");
    }

    function boundUint256(uint256 input) public pure returns (uint256) {
        return _bound(input, type(uint8).max, type(uint248).max);
    }

    function calculateCollateralTVL() public view returns (uint256 tvl) {
        for (uint8 i = 0; i < USER_COUNT; i++) {
            address user = getUser(i);
            if (!pool.isPositionExist(user)) continue;
            tvl += pool.totalPositionCollateralValue(pool.getPosition(user).collaterals);
        }
    }

    function calculateSyntheticAssetsTVL() public view returns (uint256) {
        return pool.totalFundsOnPlatforms();
    }

    receive() external payable {}
}
