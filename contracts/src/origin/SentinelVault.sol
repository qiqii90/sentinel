// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";

interface IPriceFeed {
    function price() external view returns (int256);
}

/// @title SentinelVault
/// @notice Demo leveraged-position vault on Base Sepolia (test ETH as
///         collateral). Its emergencyClose() is the destination of the
///         Reactive callback: reachable only through the callback proxy and
///         only when the injected sender is our SentinelReactive contract.
/// @dev AbstractCallback stores the proxy (service provider) and the
///      reactive contract address immutably. Getting the reactive address
///      wrong at construction is unrecoverable: deploy order is
///      reactive -> vault -> setRecipient() on the reactive contract.
contract SentinelVault is AbstractCallback {
    struct Position {
        uint256 collateral; // wei of test ETH locked
        int256 entryPrice; // feed price when the position opened
        bool open;
    }

    IPriceFeed public immutable feed;
    mapping(address => Position) public positions;

    event PositionOpened(address indexed user, uint256 collateral, int256 entryPrice);
    event PositionClosedByUser(address indexed user, uint256 collateralReturned);
    event PositionClosedByGuardian(
        address indexed user, uint256 collateralReturned, uint8 reasonCode, bytes32 evidenceHash
    );
    event PositionPartiallyClosedByGuardian(
        address indexed user,
        uint256 collateralReturned,
        uint256 collateralRemaining,
        uint8 reasonCode,
        bytes32 evidenceHash
    );

    constructor(IPayable callbackProxy_, address reactiveContract_, address feed_)
        payable
        AbstractCallback(callbackProxy_, reactiveContract_)
    {
        feed = IPriceFeed(feed_);
    }

    /// @notice Open (or top up) a demo position with test ETH collateral.
    function openPosition() external payable {
        require(msg.value > 0, "no collateral");
        Position storage p = positions[msg.sender];
        if (!p.open) {
            p.entryPrice = feed.price();
            p.open = true;
        }
        p.collateral += msg.value;
        emit PositionOpened(msg.sender, msg.value, p.entryPrice);
    }

    /// @notice Normal user exit.
    function closePosition() external {
        Position storage p = positions[msg.sender];
        require(p.open, "no position");
        uint256 amount = p.collateral;
        p.collateral = 0;
        p.open = false;
        (bool ok,) = msg.sender.call{ value: amount }("");
        require(ok, "transfer failed");
        emit PositionClosedByUser(msg.sender, amount);
    }

    /// @notice The guardian close. First argument is overwritten by the
    ///         callback proxy with the reactive contract's address; both
    ///         guards are required (see docs: Callback Contracts).
    /// @param reasonCode 1 = AI verdict CLOSE; 2 = hard-floor fallback.
    /// @param evidenceHash hash of the AI verdict record, for auditability.
    function emergencyClose(address reactive_, address user_, uint8 reasonCode, bytes32 evidenceHash)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive_)
    {
        Position storage p = positions[user_];
        require(p.open, "no position");
        uint256 amount = p.collateral;
        p.collateral = 0;
        p.open = false;
        (bool ok,) = user_.call{ value: amount }("");
        require(ok, "transfer failed");
        emit PositionClosedByGuardian(user_, amount, reasonCode, evidenceHash);
    }

    /// @notice The guardian partial close: releases `bps_` basis points
    ///         of the locked collateral back to the user and keeps the
    ///         position open on what remains. Same double guard as
    ///         emergencyClose(). A 10_000 bps release drains the position
    ///         and closes it.
    /// @param reasonCode 3 = AI verdict CLOSE_PARTIAL.
    function emergencyClosePartial(
        address reactive_,
        address user_,
        uint16 bps_,
        uint8 reasonCode,
        bytes32 evidenceHash
    ) external onlyServiceProvider onlyCallbackSender(reactive_) {
        require(bps_ > 0 && bps_ <= 10_000, "bps out of range");
        Position storage p = positions[user_];
        require(p.open, "no position");
        uint256 amount = (p.collateral * bps_) / 10_000;
        p.collateral -= amount;
        if (p.collateral == 0) {
            p.open = false;
        }
        (bool ok,) = user_.call{ value: amount }("");
        require(ok, "transfer failed");
        emit PositionPartiallyClosedByGuardian(user_, amount, p.collateral, reasonCode, evidenceHash);
    }

    /// @notice Settles outstanding callback debt from this contract's balance.
    function coverDebt() external {
        _coverDebt();
    }
}
