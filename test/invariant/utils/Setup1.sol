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

address constant BTC_USD_CHAINLINK_ORACLE = 0x6ce185860a4963106506C203335A2910413708e9;
address constant ETH_USD_CHAINLINK_ORACLE = 0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612;
address constant USDC_USD_CHAINLINK_ORACLE = 0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3;

address constant XAU_USD_CHAINLINK_ORACLE = 0x1F954Dc24a49708C26E0C1777f16750B5C6d5a2c;
address constant AAPL_USD_CHAINLINK_ORACLE = 0x8d0CC5f38f9E802475f2CFf4F9fc7000C2E1557c;
address constant TSLA_USD_CHAINLINK_ORACLE = 0x3609baAa0a9b1f0FE4d6CC01884585d0e191C3E3;
address constant MSFT_USD_CHAINLINK_ORACLE = 0xDde33fb9F21739602806580bdd73BAd831DcA867;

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

    /* ======== CONSTANTS ======== */

    address[] public users = getUsers();
    address public constant user0 = address(0xA0A0A);
    uint8 public constant USER_COUNT = 10;
    address public liquidator = address(0xB0B0B);
    uint256 public liquidationCounter = 0;

    function _beforeSetup() internal override {
        defaultForkBlockNumber[42161] = 300000000;
        fork(42161);
    }

    function _setUp() internal override {
        usdc = new USDC();
        weth = new WETH();
        wbtc = new ERC20Token("Wrapped BTC", "WBTC");

        provider = _deployProvider(address(this));
        exchanger = _deployExchanger(address(provider), 50, 50, 100, 3 minutes);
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

        pool.addCollateralToken(address(wbtc));
        pool.addCollateralToken(address(weth));
        pool.addCollateralToken(address(usdc));

        pool.setCooldownPeriod(0);

        _labels();
    }

    function getUser(uint8 index) public returns (address) {
        return address(uint160(user0) + index % USER_COUNT);
    }

    function getUsers() public returns (address[] memory _users) {
        _users = new address[](USER_COUNT);

        for (uint8 i = 0; i < USER_COUNT; i++) {
            _users[i] = getUser(i);
        }
    }

    function boundUserAmount(uint8 index, uint256 amount) public returns (uint256) {
        if (index == type(uint8).max) index--;
        return _bound(amount, 0, uint128(100 ether) * (index + 1)) + uint128(10 ether) * (index + 1);
    }

    function getToken(uint8 index) public view returns (address) {
        index = uint8(_bound(index, 0, 2));

        return index == 0 ? address(usdc) : index == 1 ? address(wbtc) : address(weth);
    }

    function getSynth(uint8 index) public view returns (address) {
        index = uint8(_bound(index, 0, 3));
        return index == 0
            ? address(xusd)
            : index == 1 ? address(gold) : index == 2 ? address(aapl) : address(msft);
    }

    function setParams(CalculationsInitParams memory _params) public {
        params = _params;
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

    function setLiquidationCounter(uint256 _liquidationCounter) public {
        liquidationCounter = _liquidationCounter;
    }

    receive() external payable {}
}
