// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title QuoterV4Mock
 * @notice Mock contract for Uniswap V4 Quoter functionality
 */
contract QuoterV4Mock {
    uint256 private _quote;

    function setQuote(uint256 quote) external {
        _quote = quote;
    }

    function quoteExactInputSingle(
        address,  // tokenIn
        address,  // tokenOut
        uint24,   // fee
        uint256,  // amountIn
        uint160   // sqrtPriceLimitX96
    ) external view returns (uint256 amountOut) {
        return _quote;
    }
}
