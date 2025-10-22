// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Vm} from "forge-std/Vm.sol";
import {IOracleAdapter} from "src/interface/IOracleAdapter.sol";

contract HistoricalOracle {
    string[8] public ASSET_SYMBOLS = ["wbtc", "aapl", "msft", "nflx", "weth", "xau", "nvda", "amzn"];

    struct PricePoint {
        uint256 timestamp;
        uint256 price;
    }

    mapping(address => string) public assetSymbols;

    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    string private constant PRICES_FILE = "test/invariant/oracle-data/prices.json";

    function supportsInterface(bytes4 interfaceId) external view returns (bool) {
        return true;
    }

    constructor() {
        // The constructor is now empty.
        // We will load price data on-demand to avoid running out of gas.
    }

    function setAssetAddresses(string memory symbol, address assetAddress) external {
        assetSymbols[assetAddress] = symbol;
    }

    function getPrice(address token) external returns (uint256) {
        (uint256 price,) = getPriceWithTimestamp(token);
        return price;
    }

    function precision() external view returns (uint256) {
        return 1e8;
    }

    function getPriceWithTimestamp(address token)
        public
        returns (uint256 price, uint256 timestamp)
    {
        (price, timestamp) = getPriceAt(token, block.timestamp);
    }

    /// @notice Finds the most recent price for a token at or before a given timestamp by fetching it from the JSON file.
    function getPriceAt(address token, uint256 timestamp) public returns (uint256, uint256) {
        string memory symbol = assetSymbols[token];
        if (
            keccak256(bytes(symbol)) == keccak256(bytes("xusd"))
                || keccak256(bytes(symbol)) == keccak256(bytes("usdc"))
        ) {
            return (1e8, block.timestamp);
        }
        require(bytes(symbol).length > 0, "Symbol not found for token");

        string[] memory cmd = new string[](3);
        cmd[0] = "jq";
        // This query finds the last price object where the timestamp is less than or equal to the requested one.
        cmd[1] = string.concat(
            ".", symbol, " | map(select(.timestamp <= ", vm.toString(timestamp), ")) | last"
        );
        cmd[2] = PRICES_FILE;

        bytes memory resultBytes = vm.ffi(cmd);
        string memory resultJson = string(resultBytes);

        // If 'last' on an empty array returns null, the result from ffi will be "null\n".
        if (bytes(resultJson).length <= 5) {
            // "null\n" is 5 bytes.
            // Fallback: if no price is found (e.g., at the start of the test), get the very first price point.
            cmd[1] = string.concat(".", symbol, " | .[0]");
            resultBytes = vm.ffi(cmd);
            resultJson = string(resultBytes);
        }

        bytes memory resultRaw = vm.parseJson(resultJson);
        PricePoint memory pp = abi.decode(resultRaw, (PricePoint));

        return (pp.price, pp.timestamp);
    }
}
