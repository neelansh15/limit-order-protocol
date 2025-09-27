// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title RouterV4Mock
 * @notice Mock contract for Uniswap V4 Router functionality
 */
contract RouterV4Mock {
    function exactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24,   // fee
        address recipient,
        uint256 amountIn,
        uint256 amountOutMinimum
    ) external payable returns (uint256 amountOut) {
        // Transfer tokenIn from sender
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        
        // Calculate amountOut based on available balance
        uint256 availableOut = IERC20(tokenOut).balanceOf(address(this));
        amountOut = availableOut > amountOutMinimum ? availableOut : amountOutMinimum;
        
        // Transfer tokenOut to recipient
        IERC20(tokenOut).transfer(recipient, amountOut);
        
        return amountOut;
    }
}
