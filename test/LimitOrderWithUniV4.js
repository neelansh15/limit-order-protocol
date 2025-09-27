const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("LimitOrderWithUniV4", function () {
    it("executes swap when price >= limit", async function () {
        const [deployer, user] = await ethers.getSigners();

        const Quoter = "0xQuoterV4"; // <-- replace with deployed v4 Quoter
        const Router = "0xRouterV4"; // <-- replace with deployed v4 Router
        const TokenIn = "0xC02aa..."; // WETH
        const TokenOut = "0xA0b8..."; // USDC
        const fee = 500;

        const LimitOrder = await ethers.getContractFactory(
            "LimitOrderWithUniV4"
        );
        const limit = await LimitOrder.deploy(
            Quoter,
            Router,
            TokenIn,
            TokenOut,
            fee
        );
        await limit.deployed();

        const weth = await ethers.getContractAt("IERC20", TokenIn);
        const amountIn = ethers.utils.parseEther("0.1");

        // Approve contract to spend user's WETH
        await weth.connect(user).approve(limit.address, amountIn);

        // Set a very low minPrice to guarantee execution
        const minPrice = ethers.utils.parseUnits("2000", 18);

        const tx = await limit
            .connect(user)
            .executeLimitOrder(amountIn, minPrice);
        await tx.wait();

        // Just check that the tx succeeded without PRICE_TOO_LOW revert
        expect(tx.hash).to.be.properHexString;
    });
});
