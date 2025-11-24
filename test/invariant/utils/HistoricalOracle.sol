// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Vm} from "forge-std/Vm.sol";
import {IOracleAdapter} from "src/interface/IOracleAdapter.sol";
import {console} from "forge-std/console.sol";

contract HistoricalOracle {
    // string[8] public ASSET_SYMBOLS = ["wbtc", "aapl", "msft", "nflx", "weth", "xau", "nvda", "amzn"];
    string[5] public ASSET_SYMBOLS = ["wbtc", "aapl", "msft", "weth", "xau"];

    function getAssetSymbols() external view returns (string[5] memory) {
        return ASSET_SYMBOLS;
    }

    struct PricePoint {
        uint256 price;
        uint256 timestamp;
    }

    address xusd;
    address usdc;

    mapping(string => PricePoint[]) public pricesHistory;
    mapping(string => PricePoint) public currentPrices;
    mapping(string => bool) public pricesLoaded;
    mapping(string => uint256) public priceIndex; // To keep track of the current position for each asset

    mapping(address => string) public assetSymbols;

    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    string private constant PRICES_FILE = "test/invariant/oracle-data/prices_5y.json";

    function supportsInterface(bytes4) external pure returns (bool) {
        return true;
    }

    function setAssetAddresses(string memory symbol, address assetAddress) external {
        assetSymbols[assetAddress] = symbol;
    }

    function setXUSDAndUSDCAddresses(address _xusd, address _usdc) external {
        xusd = _xusd;
        usdc = _usdc;
    }

    function getPrice(address token) external view returns (uint256 price) {
        (price,) = getPriceWithTimestamp(token);
    }

    function precision() external pure returns (uint256) {
        return 1e8;
    }

    uint256 public constant PRICE_FRESHNESS = 100 days;

    error PriceStale(uint256 blockTimestamp, uint256 timestamp, uint256 diff);

    function getPriceWithTimestamp(address token)
        public
        view
        returns (uint256 price, uint256 timestamp)
    {
        if (token == xusd || token == usdc) return (1e8, block.timestamp);

        string memory symbol = assetSymbols[token];
        price = currentPrices[symbol].price;
        timestamp = currentPrices[symbol].timestamp;

        if (block.timestamp - timestamp > PRICE_FRESHNESS) {
            revert PriceStale(block.timestamp, timestamp, block.timestamp - timestamp);
        }
    }

    function updateCurrentPrices() public {
        for (uint256 i = 0; i < ASSET_SYMBOLS.length; i++) {
            string memory symbol = ASSET_SYMBOLS[i];
            (uint256 price, uint256 timestamp) = getPriceAt(symbol, block.timestamp);
            currentPrices[symbol] = PricePoint(price, timestamp);
        }
    }

    function primeCacheForSymbol(string memory symbol) public {
        string[] memory cmd = new string[](3);
        cmd[0] = "jq";
        // This query selects the array and then re-maps it to ensure field order is always {timestamp, price}
        cmd[1] = string.concat(".", symbol, " | map({price: .price, timestamp: .timestamp})");
        cmd[2] = PRICES_FILE;

        bytes memory resultBytes = vm.ffi(cmd);
        string memory resultJson = string(resultBytes);

        // Now that the JSON is normalized, we can parse and decode the entire array at once.
        bytes memory pricePointsRaw = vm.parseJson(resultJson);
        PricePoint[] memory assetPrices = abi.decode(pricePointsRaw, (PricePoint[]));

        for (uint256 j = 0; j < assetPrices.length; j++) {
            pricesHistory[symbol].push(assetPrices[j]);
        }

        pricesLoaded[symbol] = true;
    }

    /// @notice Finds the most recent price for a token at or before a given timestamp by fetching it from the JSON file.
    function getPriceAt(string memory symbol, uint256 timestamp)
        private
        returns (uint256, uint256)
    {
        require(bytes(symbol).length > 0, "Symbol not found for token");

        require(pricesLoaded[symbol], "Prices not loaded for symbol");

        PricePoint[] storage assetPrices = pricesHistory[symbol];
        require(assetPrices.length > 0, "No historical data for token");

        // We can optimize this by starting search from the last known index
        uint256 currentIndex = priceIndex[symbol];

        // If the new timestamp is after the current point's timestamp, search forward
        if (assetPrices[currentIndex].timestamp <= timestamp) {
            for (uint256 i = currentIndex; i < assetPrices.length; i++) {
                if (assetPrices[i].timestamp > timestamp) {
                    priceIndex[symbol] = i - 1;
                    return (assetPrices[i - 1].price, assetPrices[i - 1].timestamp);
                }
            }
            priceIndex[symbol] = assetPrices.length - 1;
            return (
                assetPrices[assetPrices.length - 1].price,
                assetPrices[assetPrices.length - 1].timestamp
            );
        }
        // If the new timestamp is before, we have to search from the beginning (or backwards)
        else {
            for (uint256 i = 0; i < assetPrices.length; i++) {
                if (assetPrices[i].timestamp > timestamp) {
                    uint256 previousIndex = i > 0 ? i - 1 : 0;
                    priceIndex[symbol] = previousIndex;
                    return (assetPrices[previousIndex].price, assetPrices[previousIndex].timestamp);
                }
            }
        }

        // Default to the last price if no suitable price is found (should not happen if data is correct)
        return
            (
                assetPrices[assetPrices.length - 1].price,
                assetPrices[assetPrices.length - 1].timestamp
            );
    }
}
