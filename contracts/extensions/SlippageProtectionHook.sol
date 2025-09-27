// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import "@chainlink/contracts/src/v0.8/interfaces/AggregatorV3Interface.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/math/SafeCast.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";
import { SafeERC20 } from "@1inch/solidity-utils/contracts/libraries/SafeERC20.sol";
import { Address, AddressLib } from "@1inch/solidity-utils/contracts/libraries/AddressLib.sol";

import "../interfaces/ITakerInteraction.sol";
import "../interfaces/IOrderMixin.sol";

/**
 * @title Advanced Slippage Protection Hook
 * @notice Comprehensive slippage protection for 1inch limit orders using multiple validation methods
 */
contract SlippageProtectionHook is ITakerInteraction, ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;
    using SafeCast for int256;
    using Math for uint256;
    using AddressLib for Address;

    // Errors
    error SlippageToleranceExceeded();
    error StaleOraclePrice();
    error InvalidSlippageParameters();
    error UnauthorizedCaller();
    error InsufficientLiquidity();
    error PriceDeviationTooHigh();
    error InvalidExtraDataLength();
    error MEVDetected();

    // Events
    event SlippageProtectionTriggered(
        bytes32 indexed orderHash,
        uint256 expectedPrice,
        uint256 actualPrice,
        uint256 slippageBps
    );
    
    event OracleValidationFailed(
        bytes32 indexed orderHash,
        address oracle,
        uint256 stalePeriod
    );

    event MEVProtectionTriggered(
        bytes32 indexed orderHash,
        address taker,
        uint256 gasPrice,
        uint256 baseGasPrice
    );

    // Constants
    uint256 private constant _BPS_DENOMINATOR = 10000;
    uint256 private constant _ORACLE_TTL = 4 hours;
    uint256 private constant _MAX_SLIPPAGE_BPS = 1000; // 10% max
    uint256 private constant _MEV_GAS_THRESHOLD = 120; // 20% over base fee
    
    // State variables
    address private immutable _LIMIT_ORDER_PROTOCOL;
    mapping(address => bool) public authorizedCallers;
    mapping(address => AggregatorV3Interface) public tokenOracles;
    mapping(bytes32 => uint256) public orderCreationTimes;
    
    struct SlippageParams {
        uint256 maxSlippageBps;        // Maximum allowed slippage in basis points
        uint256 minLiquidityThreshold; // Minimum liquidity required
        address referenceOracle;       // Oracle for price validation
        uint256 priceToleranceBps;     // Allowed price deviation from oracle
        bool useTimeBasedValidation;   // Enable time-based checks
        uint256 maxExecutionDelay;     // Maximum delay since order creation
        bool enableMEVProtection;      // Enable MEV protection
        uint256 maxGasPrice;           // Maximum allowed gas price
    }

    modifier onlyAuthorized() {
        if (!authorizedCallers[msg.sender] && msg.sender != _LIMIT_ORDER_PROTOCOL && msg.sender != owner()) {
            revert UnauthorizedCaller();
        }
        _;
    }

    modifier onlyLimitOrderProtocol() {
        if (msg.sender != _LIMIT_ORDER_PROTOCOL) {
            revert UnauthorizedCaller();
        }
        _;
    }

    constructor(address limitOrderProtocol) Ownable(msg.sender) {
        _LIMIT_ORDER_PROTOCOL = limitOrderProtocol;
        authorizedCallers[msg.sender] = true;
    }

    /**
     * @notice Main taker interaction function with comprehensive slippage protection
     * @dev Called after maker→taker transfer but before taker→maker transfer
     */
    function takerInteraction(
        IOrderMixin.Order calldata order,
        bytes calldata /* extension */,
        bytes32 orderHash,
        address taker,
        uint256 makingAmount,
        uint256 takingAmount,
        uint256 /* remainingMakingAmount */,
        bytes calldata extraData
    ) external override onlyLimitOrderProtocol nonReentrant {
        // Decode slippage parameters from extraData
        SlippageParams memory params = _decodeSlippageParams(extraData);
        
        // Validate basic parameters
        _validateSlippageParams(params);
        
        // Store order creation time for future reference
        if (orderCreationTimes[orderHash] == 0) {
            orderCreationTimes[orderHash] = _extractOrderCreationTime(order.salt);
        }
        
        // Perform multi-layered slippage protection
        _executeSlippageProtection(
            order,
            orderHash,
            taker,
            makingAmount,
            takingAmount,
            params
        );
    }

    /**
     * @notice Comprehensive slippage protection with multiple validation layers
     */
    function _executeSlippageProtection(
        IOrderMixin.Order calldata order,
        bytes32 orderHash,
        address taker,
        uint256 makingAmount,
        uint256 takingAmount,
        SlippageParams memory params
    ) internal {
        // Layer 1: Basic ratio validation
        uint256 actualSlippageBps = _validateBasicSlippage(order, makingAmount, takingAmount, params.maxSlippageBps);
        
        // Layer 2: Oracle price validation
        if (params.referenceOracle != address(0)) {
            _validateOraclePrice(
                order,
                makingAmount,
                takingAmount,
                params.referenceOracle,
                params.priceToleranceBps
            );
        }
        
        // Layer 3: Liquidity depth validation
        if (params.minLiquidityThreshold > 0) {
            _validateLiquidityDepth(
                order.makerAsset.get(),
                order.takerAsset.get(),
                params.minLiquidityThreshold
            );
        }
        
        // Layer 4: Time-based validation
        if (params.useTimeBasedValidation) {
            _validateExecutionTiming(orderHash, params.maxExecutionDelay);
        }
        
        // Layer 5: MEV protection
        if (params.enableMEVProtection) {
            _validateMEVProtection(orderHash, taker, params.maxGasPrice);
        }

        // Emit event if slippage detected but within tolerance
        if (actualSlippageBps > 0) {
            uint256 expectedRatio = (order.takingAmount * 1e18) / order.makingAmount;
            uint256 actualRatio = (takingAmount * 1e18) / makingAmount;
            
            emit SlippageProtectionTriggered(
                orderHash,
                expectedRatio,
                actualRatio,
                actualSlippageBps
            );
        }
    }

    /**
     * @notice Validates basic price slippage against order expectations
     */
    function _validateBasicSlippage(
        IOrderMixin.Order calldata order,
        uint256 makingAmount,
        uint256 takingAmount,
        uint256 maxSlippageBps
    ) internal pure returns (uint256 slippageBps) {
        // Calculate expected ratio from order
        uint256 expectedRatio = (order.takingAmount * 1e18) / order.makingAmount;
        
        // Calculate actual execution ratio
        uint256 actualRatio = (takingAmount * 1e18) / makingAmount;
        
        if (actualRatio >= expectedRatio) {
            // Favorable slippage - maker gets more than expected
            return 0;
        } else {
            // Unfavorable slippage - calculate deviation
            slippageBps = ((expectedRatio - actualRatio) * _BPS_DENOMINATOR) / expectedRatio;
            
            if (slippageBps > maxSlippageBps) {
                revert SlippageToleranceExceeded();
            }
        }
    }

    /**
     * @notice Validates execution price against oracle reference
     */
    function _validateOraclePrice(
        IOrderMixin.Order calldata /* order */,
        uint256 makingAmount,
        uint256 takingAmount,
        address oracleAddress,
        uint256 priceToleranceBps
    ) internal view {
        AggregatorV3Interface oracle = AggregatorV3Interface(oracleAddress);
        
        (, int256 price,, uint256 updatedAt,) = oracle.latestRoundData();
        
        // Check oracle freshness
        if (block.timestamp - updatedAt > _ORACLE_TTL) {
            revert StaleOraclePrice();
        }
        
        // Calculate execution price (takingAmount per makingAmount)
        uint256 executionPrice = (takingAmount * (10 ** oracle.decimals())) / makingAmount;
        uint256 oraclePrice = price.toUint256();
        
        // Calculate price deviation
        uint256 deviationBps;
        if (executionPrice > oraclePrice) {
            deviationBps = ((executionPrice - oraclePrice) * _BPS_DENOMINATOR) / oraclePrice;
        } else {
            deviationBps = ((oraclePrice - executionPrice) * _BPS_DENOMINATOR) / oraclePrice;
        }
        
        if (deviationBps > priceToleranceBps) {
            revert PriceDeviationTooHigh();
        }
    }

    /**
     * @notice Validates sufficient liquidity depth (simplified implementation)
     */
    function _validateLiquidityDepth(
        address makerAsset,
        address takerAsset,
        uint256 minThreshold
    ) internal view {
        // In a real implementation, this would query multiple DEX pools
        // For now, we'll use a simplified check based on contract balances
        uint256 makerAssetLiquidity = IERC20(makerAsset).balanceOf(address(this));
        uint256 takerAssetLiquidity = IERC20(takerAsset).balanceOf(address(this));
        
        // Combined liquidity should meet threshold
        if (makerAssetLiquidity + takerAssetLiquidity < minThreshold) {
            revert InsufficientLiquidity();
        }
    }

    /**
     * @notice Validates execution timing constraints
     */
    function _validateExecutionTiming(
        bytes32 orderHash,
        uint256 maxExecutionDelay
    ) internal view {
        uint256 orderCreationTime = orderCreationTimes[orderHash];
        
        if (orderCreationTime == 0) {
            // Order creation time not recorded, skip validation
            return;
        }
        
        if (block.timestamp - orderCreationTime > maxExecutionDelay) {
            revert InvalidSlippageParameters();
        }
    }

    /**
     * @notice MEV protection checks
     */
    function _validateMEVProtection(
        bytes32 orderHash, 
        address taker,
        uint256 maxGasPrice
    ) internal {
        // Check if gas price is excessive (simple MEV detection)
        uint256 threshold = maxGasPrice > 0 ? maxGasPrice : block.basefee * _MEV_GAS_THRESHOLD / 100;
        
        if (tx.gasprice > threshold) {
            emit MEVProtectionTriggered(orderHash, taker, tx.gasprice, block.basefee);
            revert MEVDetected();
        }
    }

    /**
     * @notice Decodes slippage parameters from extraData
     */
    function _decodeSlippageParams(bytes calldata extraData) 
        internal 
        pure 
        returns (SlippageParams memory params) 
    {
        if (extraData.length < 192) { // Minimum required size for all parameters
            revert InvalidExtraDataLength();
        }
        
        // Decode parameters from extraData
        (
            params.maxSlippageBps,
            params.minLiquidityThreshold,
            params.referenceOracle,
            params.priceToleranceBps,
            params.useTimeBasedValidation,
            params.maxExecutionDelay,
            params.enableMEVProtection,
            params.maxGasPrice
        ) = abi.decode(
            extraData,
            (uint256, uint256, address, uint256, bool, uint256, bool, uint256)
        );
    }

    /**
     * @notice Validates slippage parameters are within acceptable ranges
     */
    function _validateSlippageParams(SlippageParams memory params) internal pure {
        if (params.maxSlippageBps > _MAX_SLIPPAGE_BPS) {
            revert InvalidSlippageParameters();
        }
        
        if (params.priceToleranceBps > _MAX_SLIPPAGE_BPS) {
            revert InvalidSlippageParameters();
        }
    }

    /**
     * @notice Extracts order creation time from salt
     */
    function _extractOrderCreationTime(uint256 salt) internal pure returns (uint256) {
        // Extract timestamp from higher bits of salt
        return salt >> 160; // Assuming timestamp is in upper 96 bits
    }

    // Admin functions
    function setAuthorizedCaller(address caller, bool authorized) external onlyOwner {
        authorizedCallers[caller] = authorized;
    }

    function setTokenOracle(address token, address oracle) external onlyOwner {
        tokenOracles[token] = AggregatorV3Interface(oracle);
    }

    function setOrderCreationTime(bytes32 orderHash, uint256 timestamp) external onlyAuthorized {
        orderCreationTimes[orderHash] = timestamp;
    }

    // View functions
    function getSlippageParams(bytes calldata extraData) external pure returns (SlippageParams memory) {
        return _decodeSlippageParams(extraData);
    }

    function calculateSlippage(
        IOrderMixin.Order calldata order,
        uint256 makingAmount,
        uint256 takingAmount
    ) external pure returns (uint256 slippageBps) {
        uint256 expectedRatio = (order.takingAmount * 1e18) / order.makingAmount;
        uint256 actualRatio = (takingAmount * 1e18) / makingAmount;
        
        if (actualRatio >= expectedRatio) {
            return 0;
        }
        
        return ((expectedRatio - actualRatio) * _BPS_DENOMINATOR) / expectedRatio;
    }

    // Emergency functions
    function emergencyWithdraw(address token, uint256 amount) external onlyOwner {
        IERC20(token).safeTransfer(owner(), amount);
    }
}
