// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
contract MockOraculo {
    int256 public precio;
    constructor(int256 p) { precio = p; }
    function decimals() external pure returns (uint8) { return 8; }
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, precio, block.timestamp, block.timestamp, 1);
    }
}
