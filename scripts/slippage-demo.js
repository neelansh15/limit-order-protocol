// Demo script showing how to use the SlippageProtectionHook
const { ethers } = require('hardhat');
const { ether } = require('../test/helpers/utils');
const { signOrder, buildOrder, buildMakerTraits, buildTakerTraits } = require('../test/helpers/orderUtils');

async function main () {
    console.log('🚀 1inch Limit Order Protocol - Slippage Protection Demo');
    console.log('='.repeat(60));

    const [, maker, taker] = await ethers.getSigners();

    // Deploy contracts
    console.log('📋 Deploying contracts...');
    
    const TokenMock = await ethers.getContractFactory('TokenMock');
    const dai = await TokenMock.deploy('DAI', 'DAI');
    const usdc = await TokenMock.deploy('USDC', 'USDC');
    await dai.waitForDeployment();
    await usdc.waitForDeployment();

    const WrappedTokenMock = await ethers.getContractFactory('WrappedTokenMock');
    const weth = await WrappedTokenMock.deploy('WETH', 'WETH');
    await weth.waitForDeployment();

    const LimitOrderProtocol = await ethers.getContractFactory('LimitOrderProtocol');
    const limitOrderProtocol = await LimitOrderProtocol.deploy(weth);
    await limitOrderProtocol.waitForDeployment();

    const SlippageProtectionHook = await ethers.getContractFactory('SlippageProtectionHook');
    const slippageHook = await SlippageProtectionHook.deploy(await limitOrderProtocol.getAddress());
    await slippageHook.waitForDeployment();

    const AggregatorMock = await ethers.getContractFactory('AggregatorMock');
    const ethOracle = await AggregatorMock.deploy(ether('0.0005')); // 1 DAI = 0.0005 ETH (2000 DAI per ETH)
    await ethOracle.waitForDeployment();

    console.log(`✅ TokenMock (DAI): ${await dai.getAddress()}`);
    console.log(`✅ TokenMock (USDC): ${await usdc.getAddress()}`);
    console.log(`✅ WETH: ${await weth.getAddress()}`);
    console.log(`✅ LimitOrderProtocol: ${await limitOrderProtocol.getAddress()}`);
    console.log(`✅ SlippageProtectionHook: ${await slippageHook.getAddress()}`);
    console.log(`✅ ETH Oracle: ${await ethOracle.getAddress()}\n`);

    // Initialize tokens
    console.log('💰 Initializing tokens and balances...');
    await dai.mint(maker.address, ether('100000'));
    await usdc.mint(taker.address, ether('100000'));
    await weth.connect(taker).deposit({ value: ether('50') });

    await dai.connect(maker).approve(limitOrderProtocol, ether('100000'));
    await usdc.connect(taker).approve(limitOrderProtocol, ether('100000'));
    await weth.connect(taker).approve(limitOrderProtocol, ether('50'));

    console.log(`💵 Maker DAI balance: ${ethers.formatEther(await dai.balanceOf(maker.address))}`);
    console.log(`💵 Taker USDC balance: ${ethers.formatEther(await usdc.balanceOf(taker.address))}`);
    console.log(`💵 Taker WETH balance: ${ethers.formatEther(await weth.balanceOf(taker.address))}\n`);

    // Demo 1: Create order with slippage protection
    console.log('📝 Demo 1: Creating limit order with slippage protection');
    console.log('-'.repeat(50));

    function buildSlippageProtectionData ({
        maxSlippageBps = 50, // 0.5% default
        minLiquidityThreshold = 0,
        referenceOracle = ethers.ZeroAddress,
        priceToleranceBps = 100, // 1% default
        useTimeBasedValidation = false,
        maxExecutionDelay = 3600, // 1 hour
        enableMEVProtection = false,
        maxGasPrice = 0,
    } = {}) {
        return ethers.AbiCoder.defaultAbiCoder().encode(
            ['uint256', 'uint256', 'address', 'uint256', 'bool', 'uint256', 'bool', 'uint256'],
            [
                maxSlippageBps,
                minLiquidityThreshold,
                referenceOracle,
                priceToleranceBps,
                useTimeBasedValidation,
                maxExecutionDelay,
                enableMEVProtection,
                maxGasPrice,
            ],
        );
    }

    // Create order: Sell 1000 DAI for 0.5 WETH (2000 DAI per ETH)
    const order = buildOrder({
        makerAsset: await dai.getAddress(),
        takerAsset: await weth.getAddress(),
        makingAmount: ether('1000'),
        takingAmount: ether('0.5'),
        maker: maker.address,
        makerTraits: buildMakerTraits({ allowPartialFill: true }),
    });

    // Configure slippage protection: 1% tolerance, oracle validation
    const slippageData = await slippageHook.getAddress() + buildSlippageProtectionData({
        maxSlippageBps: 100, // 1% slippage tolerance
        referenceOracle: await ethOracle.getAddress(), // Use ETH price oracle
        priceToleranceBps: 200, // 2% oracle deviation tolerance
        enableMEVProtection: true, // Enable MEV protection
        maxGasPrice: ethers.parseUnits('100', 'gwei'), // Max 100 gwei gas price
    }).substring(2);

    console.log('📊 Order Details:');
    console.log(`   Making Asset: DAI (${await dai.getAddress()})`);
    console.log(`   Taking Asset: WETH (${await weth.getAddress()})`);
    console.log(`   Making Amount: ${ethers.formatEther(order.makingAmount)} DAI`);
    console.log(`   Taking Amount: ${ethers.formatEther(order.takingAmount)} WETH`);
    console.log(`   Rate: ${ethers.formatEther(order.makingAmount) / ethers.formatEther(order.takingAmount)} DAI per WETH`);
    console.log('   Slippage Protection: 1% tolerance, Oracle validation, MEV protection\n');

    // Sign the order
    const chainId = (await ethers.provider.getNetwork()).chainId;
    const signature = await signOrder(order, chainId, await limitOrderProtocol.getAddress(), maker);
    const { r, yParityAndS: vs } = ethers.Signature.from(signature);

    // Demo 2: Fill order with slippage protection
    console.log('🔄 Demo 2: Filling order with slippage protection');
    console.log('-'.repeat(50));

    const takerTraits = buildTakerTraits({
        interaction: slippageData,
        makingAmount: true,
        threshold: ether('500'), // Fill half the order
    });

    console.log('🔍 Executing order fill with slippage protection...');
    
    const tx = await limitOrderProtocol.connect(taker).fillOrderArgs(
        order,
        r,
        vs,
        ether('500'), // Fill 500 DAI worth
        takerTraits.traits,
        takerTraits.args,
    );

    const receipt = await tx.wait();
    console.log(`✅ Transaction successful: ${receipt.hash}`);
    console.log(`⛽ Gas used: ${receipt.gasUsed.toString()}`);

    // Check balances after fill
    console.log('\n💰 Balances after fill:');
    console.log(`   Maker DAI: ${ethers.formatEther(await dai.balanceOf(maker.address))}`);
    console.log(`   Maker WETH: ${ethers.formatEther(await weth.balanceOf(maker.address))}`);
    console.log(`   Taker DAI: ${ethers.formatEther(await dai.balanceOf(taker.address))}`);
    console.log(`   Taker WETH: ${ethers.formatEther(await weth.balanceOf(taker.address))}`);

    // Demo 3: Test slippage calculations
    console.log('\n📈 Demo 3: Slippage calculation examples');
    console.log('-'.repeat(50));

    const testOrders = [
        {
            name: 'No slippage',
            making: ether('1000'),
            taking: ether('2000'),
            actualMaking: ether('500'),
            actualTaking: ether('1000'),
        },
        {
            name: '2% slippage',
            making: ether('1000'),
            taking: ether('2000'),
            actualMaking: ether('500'),
            actualTaking: ether('980'), // 2% less
        },
        {
            name: '5% slippage',
            making: ether('1000'),
            taking: ether('2000'),
            actualMaking: ether('500'),
            actualTaking: ether('950'), // 5% less
        },
    ];

    for (const testOrder of testOrders) {
        const order = {
            salt: 0,
            maker: ethers.ZeroAddress,
            receiver: ethers.ZeroAddress,
            makerAsset: ethers.ZeroAddress,
            takerAsset: ethers.ZeroAddress,
            makingAmount: testOrder.making,
            takingAmount: testOrder.taking,
            makerTraits: 0,
        };

        const slippageBps = await slippageHook.calculateSlippage(
            order,
            testOrder.actualMaking,
            testOrder.actualTaking,
        );

        console.log(`📊 ${testOrder.name}: ${slippageBps} basis points (${Number(slippageBps) / 100}%)`);
    }

    console.log('\n🎉 Demo completed successfully!');
    console.log('🔧 Key features demonstrated:');
    console.log('   ✅ Multi-layer slippage protection');
    console.log('   ✅ Oracle price validation');
    console.log('   ✅ MEV protection');
    console.log('   ✅ Configurable parameters');
    console.log('   ✅ Real-time slippage calculation');
    console.log('   ✅ Event emission for monitoring');
}

main()
    .then(() => process.exit(0))
    .catch((error) => {
        console.error(error);
        process.exit(1);
    });
