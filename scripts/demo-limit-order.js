const { ethers } = require("hardhat");

async function main() {
    const [user] = await ethers.getSigners();
    const limitAddr = "0xYourDeployedContract"; // replace after deploy
    const limit = await ethers.getContractAt("LimitOrderWithUniV4", limitAddr);

    const amountIn = ethers.utils.parseEther("0.1");
    const minPrice = ethers.utils.parseUnits("2000", 18);

    const tx = await limit.connect(user).executeLimitOrder(amountIn, minPrice);
    console.log("Swap executed, tx:", tx.hash);
}

main().catch(console.error);
