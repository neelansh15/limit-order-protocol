const { expect } = require('chai');
const { ethers } = require('hardhat');
const { loadFixture } = require('@nomicfoundation/hardhat-network-helpers');
const { deploySwapTokens } = require('./helpers/fixtures');
const { ether } = require('./helpers/utils');

describe('LimitOrderWithUniV4', function () {
    let addr, addr1;

    before(async function () {
        [addr, addr1] = await ethers.getSigners();
    });

    async function deployContractsAndInit () {
        const { weth, usdc } = await deploySwapTokens();

        // Deploy mock Quoter V4
        const QuoterMock = await ethers.getContractFactory('QuoterV4Mock');
        const quoter = await QuoterMock.deploy();
        await quoter.waitForDeployment();

        // Deploy mock Router V4
        const RouterMock = await ethers.getContractFactory('RouterV4Mock');
        const router = await RouterMock.deploy();
        await router.waitForDeployment();

        const TokenIn = await weth.getAddress();
        const TokenOut = await usdc.getAddress();
        const fee = 500;

        const LimitOrder = await ethers.getContractFactory('LimitOrderWithUniV4');
        const limit = await LimitOrder.deploy(
            await quoter.getAddress(),
            await router.getAddress(),
            TokenIn,
            TokenOut,
            fee,
        );
        await limit.waitForDeployment();

        // Mint tokens
        await weth.deposit({ value: ether('100') });
        await weth.connect(addr1).deposit({ value: ether('100') });
        await usdc.mint(addr, ether('1000000'));
        await usdc.mint(addr1, ether('1000000'));

        return { limit, quoter, router, weth, usdc, TokenIn, TokenOut, fee };
    }

    it('executes swap when price >= limit', async function () {
        const { limit, quoter, router, weth, usdc } = await loadFixture(deployContractsAndInit);

        const amountIn = ether('0.1');
        const expectedQuoteOut = ether('200'); // Mock quote: 0.1 ETH -> 200 USDC

        // Set up mock quoter to return expected amount
        await quoter.setQuote(expectedQuoteOut);
        
        // Set up mock router to handle the swap
        await usdc.mint(await router.getAddress(), expectedQuoteOut);

        // Approve contract to spend user's WETH
        await weth.connect(addr1).approve(await limit.getAddress(), amountIn);

        // Set a low minPrice to guarantee execution (1800 USDC per ETH)
        const minPrice = ether('1800');

        const tx = await limit
            .connect(addr1)
            .executeLimitOrder(amountIn, minPrice);
        await tx.wait();

        // Just check that the tx succeeded without PRICE_TOO_LOW revert
        expect(tx.hash).to.be.a('string');
    });
});
