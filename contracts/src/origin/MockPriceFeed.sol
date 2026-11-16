// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title MockPriceFeed
/// @notice Owner-settable price feed on Base Sepolia. Stands in for a real
///         oracle in the demo: every setPrice() emits the PriceUpdated event
///         that SentinelReactive subscribes to on Lasna.
/// @dev Event has no indexed parameters on purpose: the LogRecord arrives
///      with opCode == 1 and (price, updatedAt) ABI-encoded in `data`.
contract MockPriceFeed {
    address public owner;
    int256 public price;
    uint256 public updatedAt;

    event PriceUpdated(int256 price, uint256 updatedAt);
    event OwnershipTransferred(address indexed newOwner);

    modifier onlyOwner() {
        require(msg.sender == owner, "not owner");
        _;
    }

    constructor(int256 initialPrice_) {
        owner = msg.sender;
        price = initialPrice_;
        updatedAt = block.timestamp;
        emit PriceUpdated(initialPrice_, block.timestamp);
    }

    function setPrice(int256 price_) external onlyOwner {
        price = price_;
        updatedAt = block.timestamp;
        emit PriceUpdated(price_, block.timestamp);
    }

    function transferOwnership(address newOwner_) external onlyOwner {
        owner = newOwner_;
        emit OwnershipTransferred(newOwner_);
    }
}
