// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";

import { MockPriceFeed } from "../src/origin/MockPriceFeed.sol";
import { SentinelVault } from "../src/origin/SentinelVault.sol";
import { SentinelReactive } from "../src/reactive/SentinelReactive.sol";
import { MockSystemContract, MockCallbackProxy } from "./Mocks.sol";

address constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;

// ---------------------------------------------------------------------------
// MockPriceFeed
// ---------------------------------------------------------------------------

contract MockPriceFeedTest is Test {
    MockPriceFeed internal feed;
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        feed = new MockPriceFeed(2000);
    }

    function test_InitialPrice() public view {
        assertEq(feed.price(), 2000);
    }

    function test_SetPriceEmitsPriceUpdated() public {
        vm.expectEmit(false, false, false, true, address(feed));
        emit MockPriceFeed.PriceUpdated(1500, block.timestamp);
        feed.setPrice(1500);
        assertEq(feed.price(), 1500);
    }

    function test_SetPriceRevertsForNonOwner() public {
        vm.prank(stranger);
        vm.expectRevert("not owner");
        feed.setPrice(1);
    }
}

// ---------------------------------------------------------------------------
// SentinelVault
// ---------------------------------------------------------------------------

contract SentinelVaultTest is Test {
    MockPriceFeed internal feed;
    MockCallbackProxy internal proxy;
    SentinelVault internal vault;
    address internal reactiveAddr = makeAddr("sentinelReactive");
    address internal user = makeAddr("user");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        feed = new MockPriceFeed(2000);
        proxy = new MockCallbackProxy();
        vault = new SentinelVault(IPayable(payable(address(proxy))), reactiveAddr, address(feed));
        vm.deal(user, 10 ether);
        vm.prank(user);
        vault.openPosition{ value: 2 ether }();
    }

    function test_OpenPositionAccounting() public view {
        (uint256 collateral, int256 entryPrice, bool open) = vault.positions(user);
        assertEq(collateral, 2 ether);
        assertEq(entryPrice, 2000);
        assertTrue(open);
    }

    function test_ClosePositionReturnsCollateral() public {
        vm.prank(user);
        vault.closePosition();
        assertEq(user.balance, 10 ether);
        (uint256 collateral,, bool open) = vault.positions(user);
        assertEq(collateral, 0);
        assertFalse(open);
    }

    function test_EmergencyCloseRevertsForDirectCaller() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, address(proxy))
        );
        vault.emergencyClose(reactiveAddr, user, 1, bytes32("evidence"));
    }

    function test_EmergencyCloseRevertsForProxyWithForgedSender() public {
        address forged = makeAddr("forgedReactive");
        vm.prank(address(proxy));
        vm.expectRevert(
            abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, forged, reactiveAddr)
        );
        vault.emergencyClose(forged, user, 1, bytes32("evidence"));
    }

    function test_EmergencyCloseViaProxyClosesAndPaysOut() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit SentinelVault.PositionClosedByGuardian(user, 2 ether, 1, bytes32("evidence"));
        vm.prank(address(proxy));
        vault.emergencyClose(reactiveAddr, user, 1, bytes32("evidence"));
        assertEq(user.balance, 10 ether);
        (uint256 collateral,, bool open) = vault.positions(user);
        assertEq(collateral, 0);
        assertFalse(open);
    }

    function test_EmergencyClosePartialReleasesHalfAndStaysOpen() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit SentinelVault.PositionPartiallyClosedByGuardian(user, 1 ether, 1 ether, 3, bytes32("ev"));
        vm.prank(address(proxy));
        vault.emergencyClosePartial(reactiveAddr, user, 5000, 3, bytes32("ev"));
        assertEq(user.balance, 9 ether);
        (uint256 collateral,, bool open) = vault.positions(user);
        assertEq(collateral, 1 ether);
        assertTrue(open);
        // The remainder is still the user's to withdraw normally.
        vm.prank(user);
        vault.closePosition();
        assertEq(user.balance, 10 ether);
    }

    function test_EmergencyClosePartialRevertsForDirectCaller() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, address(proxy))
        );
        vault.emergencyClosePartial(reactiveAddr, user, 5000, 3, bytes32("ev"));
    }

    function test_EmergencyClosePartialRevertsForForgedSender() public {
        address forged = makeAddr("forgedReactive");
        vm.prank(address(proxy));
        vm.expectRevert(
            abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, forged, reactiveAddr)
        );
        vault.emergencyClosePartial(forged, user, 5000, 3, bytes32("ev"));
    }

    function test_EmergencyClosePartialFullBpsClosesPosition() public {
        vm.prank(address(proxy));
        vault.emergencyClosePartial(reactiveAddr, user, 10_000, 3, bytes32("ev"));
        assertEq(user.balance, 10 ether);
        (,, bool open) = vault.positions(user);
        assertFalse(open);
    }
}

// ---------------------------------------------------------------------------
// SentinelReactive + the full loop
// ---------------------------------------------------------------------------

contract SentinelReactiveTest is Test {
    MockPriceFeed internal feed;
    MockCallbackProxy internal proxy;
    SentinelVault internal vault;
    SentinelReactive internal reactive;
    MockSystemContract internal sys;

    address internal user = makeAddr("user");
    address internal agent = makeAddr("aiAgent");
    address internal stranger = makeAddr("stranger");

    int256 internal constant START_PRICE = 2000;
    int256 internal constant TRIGGER = 1900;
    int256 internal constant FLOOR = 1500;
    bytes32 internal constant REASON = bytes32("model-reason-v1");

    function setUp() public {
        // Etch the mock system contract at the hardcoded SYSTEM address
        // before anything talks to it (SentinelReactive subscribes in
        // its constructor).
        MockSystemContract impl = new MockSystemContract();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        sys = MockSystemContract(payable(SYSTEM_ADDR));

        feed = new MockPriceFeed(START_PRICE);
        reactive = new SentinelReactive(address(feed), user, TRIGGER);
        proxy = new MockCallbackProxy();
        vault = new SentinelVault(IPayable(payable(address(proxy))), address(reactive), address(feed));
        reactive.setRecipient(address(vault));
        reactive.setAiAgent(agent);
        reactive.setHardFloor(FLOOR);

        vm.deal(user, 10 ether);
        vm.prank(user);
        vault.openPosition{ value: 2 ether }();
    }

    // -- helpers -----------------------------------------------------------

    function _priceLog(int256 price) internal view returns (IReactive.LogRecord memory log_) {
        log_.chainId = 84532;
        log_.contractAddress = address(feed);
        log_.topic0 = uint256(keccak256("PriceUpdated(int256,uint256)"));
        log_.data = abi.encode(price, block.timestamp);
        log_.opCode = 1;
    }

    function _tick(int256 price) internal {
        vm.prank(SYSTEM_ADDR);
        reactive.react(_priceLog(price));
    }

    function _selector(bytes memory payload) internal pure returns (bytes4 sel) {
        assembly {
            sel := mload(add(payload, 32))
        }
    }

    /// @dev Everything after the 4-byte selector, as a fresh bytes array
    ///      (memory bytes cannot be sliced directly).
    function _args(bytes memory payload) internal pure returns (bytes memory out) {
        out = new bytes(payload.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = payload[i + 4];
        }
    }

    function _openRequest() internal returns (uint256 id) {
        _tick(TRIGGER); // price at trigger opens the review
        id = reactive.pendingRequestOf(user);
        assertTrue(id != 0, "request should be pending");
    }

    // -- subscription / react() filtering ----------------------------------

    function test_ConstructorSubscribesToFeed() public view {
        assertEq(sys.subscribeCount(), 1);
        assertEq(sys.lastSubscribeChainId(), 84532);
        assertEq(sys.lastSubscribeContract(), address(feed));
    }

    function test_ReactRevertsForNonSystemCaller() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, SYSTEM_ADDR)
        );
        reactive.react(_priceLog(TRIGGER));
    }

    function test_ReactIgnoresPriceAboveTrigger() public {
        _tick(START_PRICE);
        assertEq(reactive.nextRequestId(), 1);
        assertEq(reactive.pendingRequestOf(user), 0);
    }

    function test_ReactIgnoresWrongTopic() public {
        IReactive.LogRecord memory log_ = _priceLog(TRIGGER);
        log_.topic0 = uint256(keccak256("SomethingElse(int256,uint256)"));
        vm.prank(SYSTEM_ADDR);
        reactive.react(log_);
        assertEq(reactive.nextRequestId(), 1);
    }

    function test_ReactIgnoresNonLogOpCode() public {
        IReactive.LogRecord memory log_ = _priceLog(TRIGGER);
        log_.opCode = 0;
        vm.prank(SYSTEM_ADDR);
        reactive.react(log_);
        assertEq(reactive.nextRequestId(), 1);
    }

    // -- request opening + dedup -------------------------------------------

    function test_TickAtTriggerOpensExactlyOneRequest() public {
        vm.expectEmit(true, true, false, true, address(reactive));
        emit SentinelReactive.AiReviewRequested(1, user, TRIGGER, TRIGGER);
        _tick(TRIGGER);
        assertEq(reactive.pendingRequestOf(user), 1);
        (address reqUser, int256 atTrigger,, bool pending,,,) = reactive.requests(1);
        assertEq(reqUser, user);
        assertEq(atTrigger, TRIGGER);
        assertTrue(pending);
    }

    function test_SecondTickWhilePendingOpensNothing() public {
        _openRequest();
        _tick(TRIGGER - 10);
        _tick(TRIGGER - 20);
        assertEq(reactive.nextRequestId(), 2, "dedup: still only request 1 exists");
        assertEq(reactive.pendingRequestOf(user), 1);
    }

    function test_ExpiredPendingIsClearedAndReopenedOnNextTick() public {
        uint256 first = _openRequest();
        vm.warp(block.timestamp + 601); // past the 600 s verdict TTL
        _tick(TRIGGER - 10);
        uint256 second = reactive.pendingRequestOf(user);
        assertTrue(second != 0 && second != first, "a fresh request should be open");
        (,,, bool pending,,,) = reactive.requests(first);
        assertFalse(pending, "the expired request must be cleared");
    }

    // -- verdict intake ------------------------------------------------------

    function test_SubmitVerdictRevertsForNonAgent() public {
        uint256 id = _openRequest();
        vm.prank(stranger);
        vm.expectRevert("not ai agent");
        reactive.submitVerdict(id, SentinelReactive.Verdict.Close, 90, REASON);
    }

    function test_SubmitVerdictRevertsWithoutPendingRequest() public {
        vm.prank(agent);
        vm.expectRevert("no pending request");
        reactive.submitVerdict(99, SentinelReactive.Verdict.Close, 90, REASON);
    }

    function test_HoldVerdictRequestsNoCallback() public {
        uint256 id = _openRequest();
        vm.prank(agent);
        reactive.submitVerdict(id, SentinelReactive.Verdict.Hold, 95, REASON);
        assertEq(sys.callbackCount(), 0);
        assertEq(reactive.pendingRequestOf(user), 0);
    }

    function test_CloseBelowMinConfidenceRequestsNoCallback() public {
        uint256 id = _openRequest();
        vm.prank(agent);
        reactive.submitVerdict(id, SentinelReactive.Verdict.Close, 69, REASON);
        assertEq(sys.callbackCount(), 0);
    }

    function test_ExpiredVerdictIsIgnoredAndClearsPending() public {
        uint256 id = _openRequest();
        vm.warp(block.timestamp + 601);
        vm.expectEmit(true, false, false, true, address(reactive));
        emit SentinelReactive.VerdictIgnored(id, "expired");
        vm.prank(agent);
        reactive.submitVerdict(id, SentinelReactive.Verdict.Close, 95, REASON);
        assertEq(sys.callbackCount(), 0);
        assertEq(reactive.pendingRequestOf(user), 0);
    }

    // -- the full loop: tick -> request -> verdict -> callback -> vault ------

    function test_FullLoopConfidentCloseClosesPosition() public {
        uint256 id = _openRequest();

        vm.expectEmit(true, false, false, true, address(reactive));
        emit SentinelReactive.CloseCallbackRequested(id, user);
        vm.prank(agent);
        reactive.submitVerdict(id, SentinelReactive.Verdict.Close, 90, REASON);

        // Exactly one callback, addressed to the vault on Base Sepolia,
        // carrying an emergencyClose payload for our user, reasonCode 1.
        assertEq(sys.callbackCount(), 1);
        (uint256 chainId, address recipient, uint64 gasLimit, bytes memory payload) = sys.callbackAt(0);
        assertEq(chainId, 84532);
        assertEq(recipient, address(vault));
        assertEq(gasLimit, 500_000);
        assertEq(_selector(payload), bytes4(keccak256("emergencyClose(address,address,uint8,bytes32)")));
        (address placeholder, address cbUser, uint8 reasonCode, bytes32 evidence) =
            abi.decode(_args(payload), (address, address, uint8, bytes32));
        assertEq(placeholder, address(0));
        assertEq(cbUser, user);
        assertEq(reasonCode, 1);
        assertEq(evidence, REASON);

        // The proxy delivers it, overwriting arg 0 with the reactive
        // contract's address; the vault closes the position and pays out.
        vm.expectEmit(true, false, false, true, address(vault));
        emit SentinelVault.PositionClosedByGuardian(user, 2 ether, 1, REASON);
        vm.prank(address(proxy));
        vault.emergencyClose(address(reactive), cbUser, reasonCode, evidence);
        assertEq(user.balance, 10 ether);
        (,, bool open) = vault.positions(user);
        assertFalse(open);
    }

    function test_FullLoopClosePartialReleasesHalf() public {
        uint256 id = _openRequest();

        vm.expectEmit(true, true, false, true, address(reactive));
        emit SentinelReactive.PartialCloseCallbackRequested(id, user, 5000);
        vm.prank(agent);
        reactive.submitVerdict(id, SentinelReactive.Verdict.ClosePartial, 85, REASON);

        assertEq(sys.callbackCount(), 1);
        (,, , bytes memory payload) = sys.callbackAt(0);
        assertEq(
            _selector(payload),
            bytes4(keccak256("emergencyClosePartial(address,address,uint16,uint8,bytes32)"))
        );
        (, address cbUser, uint16 bps, uint8 reasonCode, bytes32 evidence) =
            abi.decode(_args(payload), (address, address, uint16, uint8, bytes32));
        assertEq(cbUser, user);
        assertEq(bps, 5000);
        assertEq(reasonCode, 3);
        assertEq(evidence, REASON);

        vm.prank(address(proxy));
        vault.emergencyClosePartial(address(reactive), cbUser, bps, reasonCode, evidence);
        assertEq(user.balance, 9 ether, "half the collateral comes back");
        (uint256 collateral,, bool open) = vault.positions(user);
        assertEq(collateral, 1 ether);
        assertTrue(open, "position survives a partial close");
    }

    function test_ClosePartialBelowMinConfidenceRequestsNoCallback() public {
        uint256 id = _openRequest();
        vm.prank(agent);
        reactive.submitVerdict(id, SentinelReactive.Verdict.ClosePartial, 50, REASON);
        assertEq(sys.callbackCount(), 0);
    }

    // -- hard floor fallback --------------------------------------------------

    function test_HardFloorClosesImmediatelyWithNoRequest() public {
        vm.expectEmit(true, false, false, true, address(reactive));
        emit SentinelReactive.HardFloorTriggered(user, FLOOR, 0);
        _tick(FLOOR);
        assertEq(reactive.pendingRequestOf(user), 0, "no AI request is opened at the floor");
        assertEq(sys.callbackCount(), 1);
        (,, , bytes memory payload) = sys.callbackAt(0);
        (, , uint8 reasonCode,) = abi.decode(_args(payload), (address, address, uint8, bytes32));
        assertEq(reasonCode, 2, "reasonCode 2 = hard-floor fallback");

        vm.prank(address(proxy));
        vault.emergencyClose(address(reactive), user, reasonCode, bytes32(0));
        assertEq(user.balance, 10 ether);
    }

    function test_HardFloorOverridesPendingRequestWhenAgentIsSilent() public {
        uint256 id = _openRequest();
        // The agent never answers; the price keeps falling to the floor.
        _tick(FLOOR - 1);
        assertEq(sys.callbackCount(), 1, "floor closes without any verdict");
        assertEq(reactive.pendingRequestOf(user), 0);
        (,,, bool pending,,,) = reactive.requests(id);
        assertFalse(pending, "the abandoned request is resolved by the floor");
        // A late verdict now finds nothing pending.
        vm.prank(agent);
        vm.expectRevert("no pending request");
        reactive.submitVerdict(id, SentinelReactive.Verdict.Close, 99, REASON);
    }

    function test_HardFloorDisabledWhenZero() public {
        reactive.setHardFloor(0);
        _tick(FLOOR);
        assertEq(sys.callbackCount(), 0);
        assertTrue(reactive.pendingRequestOf(user) != 0, "falls back to a normal AI request");
    }

    // -- owner policy guards ---------------------------------------------------

    function test_SetHardFloorMustSitBelowTrigger() public {
        vm.expectRevert("floor must be below trigger");
        reactive.setHardFloor(TRIGGER);
    }

    function test_SetPartialBpsRangeChecked() public {
        vm.expectRevert("bps out of range");
        reactive.setPartialBps(10_000);
        reactive.setPartialBps(2500);
        assertEq(reactive.partialBps(), 2500);
    }

    function test_PolicySettersAreOwnerOnly() public {
        vm.prank(stranger);
        vm.expectRevert("not owner");
        reactive.setHardFloor(1000);
    }

    // -- debt -------------------------------------------------------------------

    function test_CoverDebtPaysSystemFromBalance() public {
        sys.setDebt(0.1 ether);
        vm.deal(address(reactive), 1 ether);
        reactive.coverDebt();
        assertEq(SYSTEM_ADDR.balance, 0.1 ether);
        assertEq(address(reactive).balance, 0.9 ether);
    }
}
