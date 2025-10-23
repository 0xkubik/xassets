// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Vm} from "forge-std/Vm.sol";
import {IOracleAdapter} from "src/interface/IOracleAdapter.sol";
import {console} from "forge-std/console.sol";

contract HistoricalOracle {
    string[8] public ASSET_SYMBOLS = ["wbtc", "aapl", "msft", "nflx", "weth", "xau", "nvda", "amzn"];

    function getAssetSymbols() external view returns (string[8] memory) {
        return ASSET_SYMBOLS;
    }

    struct PricePoint {
        uint256 price;
        uint256 timestamp;
    }

    address xusd;
    address usdc;

    mapping(string => PricePoint[]) public prices;
    mapping(string => bool) public pricesLoaded;
    mapping(string => uint256) public priceIndex; // To keep track of the current position for each asset

    mapping(address => string) public assetSymbols;

    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    string private constant PRICES_FILE = "test/invariant/oracle-data/prices.json";

    function supportsInterface(bytes4) external pure returns (bool) {
        return true;
    }

    constructor() {
        // The constructor is now empty.
        // We will load price data on-demand to avoid running out of gas.
    }

    function setAssetAddresses(string memory symbol, address assetAddress) external {
        assetSymbols[assetAddress] = symbol;
    }

    function setXUSDAndUSDCAddresses(address _xusd, address _usdc) external {
        xusd = _xusd;
        usdc = _usdc;
    }

    function getPrice(address token) external view returns (uint256) {
        (uint256 price,) = getPriceWithTimestamp(token);
        return price;
    }

    function precision() external pure returns (uint256) {
        return 1e8;
    }

    function getPriceWithTimestamp(address token)
        public
        view
        returns (uint256 price, uint256 timestamp)
    {
        (price, timestamp) = getPriceAt(token, block.timestamp);
    }

    function primeCacheForSymbol(string memory symbol) public {
        if (pricesLoaded[symbol]) {
            return;
        }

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
            prices[symbol].push(assetPrices[j]);
        }

        pricesLoaded[symbol] = true;
    }

    /// @notice Finds the most recent price for a token at or before a given timestamp by fetching it from the JSON file.
    function getPriceAt(address token, uint256 timestamp) public view returns (uint256, uint256) {
        string memory symbol = assetSymbols[token];
        if (token == xusd || token == usdc) {
            return (1e8, block.timestamp);
        }
        require(bytes(symbol).length > 0, "Symbol not found for token");

        require(pricesLoaded[symbol], "Prices not loaded for symbol");

        PricePoint[] storage assetPrices = prices[symbol];
        require(assetPrices.length > 0, "No historical data for token");

        // We can optimize this by starting search from the last known index
        uint256 currentIndex = priceIndex[symbol];

        // If the new timestamp is after the current point's timestamp, search forward
        if (assetPrices[currentIndex].timestamp <= timestamp) {
            for (uint256 i = currentIndex; i < assetPrices.length; i++) {
                if (assetPrices[i].timestamp > timestamp) {
                    // This is a view function, so we cannot update the index.
                    // priceIndex[symbol] = i - 1;
                    return (assetPrices[i - 1].price, assetPrices[i - 1].timestamp);
                }
            }
            // If we've reached the end, it's the last known price
            // This is a view function, so we cannot update the index.
            // priceIndex[symbol] = assetPrices.length - 1;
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
                    // This is a view function, so we cannot update the index.
                    // priceIndex[symbol] = previousIndex;
                    return (assetPrices[previousIndex].price, assetPrices[previousIndex].timestamp);
                }
            }
        }

        // Default to the last price if no suitable price is found (should not happen if data is correct)
        return (
            assetPrices[assetPrices.length - 1].price, assetPrices[assetPrices.length - 1].timestamp
        );
    }
}
