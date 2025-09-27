// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title LimitOrderWithUniV4
 * @notice Checks Uniswap v4 pool price and executes a swap when limit price is satisfied.
 * @dev Deploy this with addresses of the Uniswap v4 Router/Quoter and the tokens.
 */
interface IQuoterV4 {
    function quoteExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn,
        uint160 sqrtPriceLimitX96
    ) external returns (uint256 amountOut);
}

interface ISwapRouterV4 {
    function exactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        address recipient,
        uint256 amountIn,
        uint256 amountOutMinimum
    ) external payable returns (uint256 amountOut);
}

contract LimitOrderWithUniV4 {
    IQuoterV4 public immutable quoter;
    ISwapRouterV4 public immutable router;
    address public immutable tokenIn;
    address public immutable tokenOut;
    uint24 public immutable poolFee;

    constructor(
        address _quoter,
        address _router,
        address _tokenIn,
        address _tokenOut,
        uint24 _poolFee
    ) {
        quoter = IQuoterV4(_quoter);
        router = ISwapRouterV4(_router);
        tokenIn = _tokenIn;
        tokenOut = _tokenOut;
        poolFee = _poolFee;
    }

    /**
     * @notice Executes swap if quote meets limit price
     * @param amountIn Amount of tokenIn to swap
     * @param minPrice Minimum acceptable price (tokenOut per tokenIn, scaled by 1e18)
     */
    function executeLimitOrder(uint256 amountIn, uint256 minPrice)
        external
        returns (uint256 amountOut)
    {
        // Pull tokens from user
        require(
            IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn),
            "TRANSFER_IN_FAIL"
        );
        IERC20(tokenIn).approve(address(router), amountIn);

        // Quote output
        uint256 quoteOut = quoter.quoteExactInputSingle(
            tokenIn,
            tokenOut,
            poolFee,
            amountIn,
            0
        );

        // price = quoteOut / amountIn * 1e18
        uint256 price = (quoteOut * 1e18) / amountIn;
        require(price >= minPrice, "PRICE_TOO_LOW");

        // Execute swap
        amountOut = router.exactInputSingle(
            tokenIn,
            tokenOut,
            poolFee,
            msg.sender,
            amountIn,
            quoteOut * 995 / 1000 // 0.5% slippage guard
        );
    }
}

interface IERC20 {
    function approve(address spender, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}
