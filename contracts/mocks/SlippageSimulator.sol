// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@1inch/solidity-utils/contracts/libraries/SafeERC20.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

import "../interfaces/ITakerInteraction.sol";
import "../interfaces/IOrderMixin.sol";

/**
 * @title Slippage Simulator
 * @notice Contract to simulate various slippage scenarios for testing
 */
contract SlippageSimulator is ITakerInteraction, Ownable {
    using SafeERC20 for IERC20;
    using Math for uint256;

    error UnauthorizedCaller();

    // Simulation parameters
    struct SimulationParams {
        uint256 slippageFactorBps;  // Slippage to simulate in basis points
        bool shouldRevert;          // Whether to revert the transaction
        uint256 delayBlocks;        // Number of blocks to simulate delay
        bool simulateMEV;           // Whether to simulate MEV attack
    }

    address private immutable _LIMIT_ORDER_PROTOCOL;
    mapping(bytes32 => SimulationParams) public orderSimulations;
    uint256 public constant BPS_DENOMINATOR = 10000;

    modifier onlyLimitOrderProtocol() {
        if (msg.sender != _LIMIT_ORDER_PROTOCOL) {
            revert UnauthorizedCaller();
        }
        _;
    }

    constructor(address limitOrderProtocol) Ownable(msg.sender) {
        _LIMIT_ORDER_PROTOCOL = limitOrderProtocol;
    }

    /**
     * @notice Taker interaction that simulates slippage scenarios
     */
    function takerInteraction(
        IOrderMixin.Order calldata order,
        bytes calldata /* extension */,
        bytes32 orderHash,
        address /* taker */,
        uint256 makingAmount,
        uint256 takingAmount,
        uint256 /* remainingMakingAmount */,
        bytes calldata extraData
    ) external override onlyLimitOrderProtocol {
        SimulationParams memory params = orderSimulations[orderHash];
        
        // If no simulation set, use extraData
        if (params.slippageFactorBps == 0 && extraData.length >= 32) {
            params.slippageFactorBps = abi.decode(extraData, (uint256));
        }

        // Simulate slippage by transferring less than expected
        if (params.slippageFactorBps > 0) {
            _simulateSlippage(
                order,
                makingAmount,
                takingAmount,
                params.slippageFactorBps
            );
        }

        // Simulate transaction delay
        if (params.delayBlocks > 0) {
            _simulateDelay(params.delayBlocks);
        }

        // Simulate MEV attack by manipulating gas price
        if (params.simulateMEV) {
            _simulateMEVAttack();
        }

        // Revert if configured to do so
        if (params.shouldRevert) {
            revert("Simulated failure");
        }
    }

    /**
     * @notice Simulates price slippage by reducing output
     */
    function _simulateSlippage(
        IOrderMixin.Order calldata /* order */,
        uint256 /* makingAmount */,
        uint256 takingAmount,
        uint256 slippageFactorBps
    ) internal pure {
        // Calculate the slippage amount
        uint256 slippageAmount = (takingAmount * slippageFactorBps) / BPS_DENOMINATOR;
        
        // In a real scenario, this would affect the actual transfer
        // For testing, we just validate the calculation
        require(slippageAmount <= takingAmount, "Invalid slippage simulation");
    }

    /**
     * @notice Simulates execution delay
     */
    function _simulateDelay(uint256 delayBlocks) internal pure {
        // In testing environment, this would be handled by the test framework
        // Here we just check that delay is reasonable
        require(delayBlocks < 100, "Delay too long");
    }

    /**
     * @notice Simulates MEV attack conditions
     */
    function _simulateMEVAttack() internal view {
        // Check if gas price is artificially high
        require(tx.gasprice > block.basefee * 150 / 100, "MEV simulation requires high gas");
    }

    // Configuration functions
    function setOrderSimulation(
        bytes32 orderHash,
        uint256 slippageFactorBps,
        bool shouldRevert,
        uint256 delayBlocks,
        bool simulateMEV
    ) external onlyOwner {
        orderSimulations[orderHash] = SimulationParams({
            slippageFactorBps: slippageFactorBps,
            shouldRevert: shouldRevert,
            delayBlocks: delayBlocks,
            simulateMEV: simulateMEV
        });
    }

    function clearOrderSimulation(bytes32 orderHash) external onlyOwner {
        delete orderSimulations[orderHash];
    }

    // Utility functions for testing
    function simulateSlippageAmount(
        uint256 amount,
        uint256 slippageBps
    ) external pure returns (uint256) {
        return amount - (amount * slippageBps) / BPS_DENOMINATOR;
    }

    function calculatePriceImpact(
        uint256 expectedAmount,
        uint256 actualAmount
    ) external pure returns (uint256 impactBps) {
        if (actualAmount >= expectedAmount) {
            return 0;
        }
        return ((expectedAmount - actualAmount) * BPS_DENOMINATOR) / expectedAmount;
    }
}
