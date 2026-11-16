// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/// @notice Stand-in for the Reactive system contract. Tests etch this
///         code at the hardcoded SYSTEM address (0x8888...8888) with
///         vm.etch, then read the recorded subscriptions and callback
///         requests back through the same address. Storage starts zeroed
///         at the etched address, which is what the tests rely on.
contract MockSystemContract {
    uint256 public subscribeCount;
    uint256 public lastSubscribeChainId;
    address public lastSubscribeContract;
    uint256 public debtAmount; // returned by debt(); tests may set it

    ISystemContract.CallbackConfiguration_V_1_0[] internal _callbacks;

    function subscribe(
        uint256 chainId_,
        address contract_,
        uint256 topic0_,
        uint256 topic1_,
        uint256 topic2_,
        uint256 topic3_
    ) external {
        topic0_;
        topic1_;
        topic2_;
        topic3_;
        subscribeCount++;
        lastSubscribeChainId = chainId_;
        lastSubscribeContract = contract_;
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external { }

    function requestCallback(ISystemContract.CallbackVersion, bytes memory) external {
        // Legacy path: Sentinel does not use it; nothing to record.
    }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory config_) external {
        _callbacks.push(config_);
    }

    function callbackCount() external view returns (uint256) {
        return _callbacks.length;
    }

    function callbackAt(uint256 i_)
        external
        view
        returns (uint256 chainId, address recipient, uint64 gasLimit, bytes memory payload)
    {
        ISystemContract.CallbackConfiguration_V_1_0 storage c = _callbacks[i_];
        return (c.chainId, c.recipient, c.gasLimit, c.payload);
    }

    function setDebt(uint256 amount_) external {
        debtAmount = amount_;
    }

    function debt(address) external view returns (uint256) {
        return debtAmount;
    }

    receive() external payable { }
}

/// @notice Minimal stand-in for the Base Sepolia callback proxy: the
///         vault only checks that emergencyClose's caller IS this
///         address (and what debt() says, for coverDebt()).
contract MockCallbackProxy {
    function debt(address) external pure returns (uint256) {
        return 0;
    }

    receive() external payable { }
}
