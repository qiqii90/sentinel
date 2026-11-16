// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";

/// @title SentinelReactive
/// @notice The on-chain half of the AI guardian, deployed on Lasna.
///         Subscribes to MockPriceFeed.PriceUpdated on Base Sepolia. When the
///         price crosses the policy trigger it does NOT close anything by
///         itself: it opens an AI review request. The off-chain agent
///         answers with submitVerdict(); only a confident CLOSE verdict
///         makes this contract request the closing callback to the vault.
/// @dev Deployment order matters: deploy this first, then SentinelVault
///      with this contract's address, then setRecipient(vault) here.
///      Timers use timestamps (Base Sepolia blocks are ~200 ms; block
///      counts are meaningless for deadlines there — and verdict expiry
///      is measured on Lasna anyway).
contract SentinelReactive is AbstractReactive {
    // ---- Constants -------------------------------------------------------

    uint256 public constant ORIGIN_CHAIN_ID = 84532; // Base Sepolia
    uint256 public constant DESTINATION_CHAIN_ID = 84532; // Base Sepolia
    uint64 private constant CALLBACK_GAS_LIMIT = 500_000; // protocol min: 100_000
    uint256 private constant VERDICT_TTL = 600; // seconds; verdicts expire
    bytes32 private constant PRICE_UPDATED_TOPIC =
        keccak256("PriceUpdated(int256,uint256)");

    // ---- Types -----------------------------------------------------------

    enum Verdict {
        None,
        Close,
        Hold,
        ClosePartial
    }

    struct ReviewRequest {
        address user;
        int256 priceAtTrigger;
        uint256 requestedAt; // block.timestamp
        bool pending;
        Verdict verdict;
        uint8 confidence;
        bytes32 reasonHash;
    }

    // ---- State -----------------------------------------------------------

    address public owner;
    address public aiAgent; // EOA/service allowed to submit verdicts
    address public recipient; // SentinelVault on Base Sepolia
    address public watchedUser; // the protected position owner (demo: one)
    int256 public triggerPrice; // review opens when price <= trigger
    int256 public hardFloorPrice; // price <= floor: close with NO AI review
    uint8 public minConfidence = 70; // CLOSE needs at least this
    uint16 public partialBps = 5000; // CLOSE_PARTIAL releases this share
    uint256 public nextRequestId = 1;
    mapping(uint256 => ReviewRequest) public requests;
    /// @notice The one live review request per user (0 = none). This is
    ///         the dedup guard: while a request is pending and unexpired,
    ///         further price ticks open nothing.
    mapping(address => uint256) public pendingRequestOf;

    address private immutable _feed;

    // ---- Events ----------------------------------------------------------

    event AiReviewRequested(
        uint256 indexed requestId, address indexed user, int256 price, int256 triggerPrice
    );
    event VerdictAccepted(uint256 indexed requestId, Verdict verdict, uint8 confidence);
    event VerdictIgnored(uint256 indexed requestId, string why);
    event CloseCallbackRequested(uint256 indexed requestId, address indexed user);
    event PartialCloseCallbackRequested(uint256 indexed requestId, address indexed user, uint16 bps);
    event HardFloorTriggered(address indexed user, int256 price, uint256 requestId);

    modifier onlyOwner() {
        require(msg.sender == owner, "not owner");
        _;
    }

    // ---- Construction ----------------------------------------------------

    /// @param feed_ MockPriceFeed address on Base Sepolia.
    /// @param watchedUser_ position owner being protected.
    /// @param triggerPrice_ review opens at or below this price.
    constructor(address feed_, address watchedUser_, int256 triggerPrice_) payable {
        owner = msg.sender;
        _feed = feed_;
        watchedUser = watchedUser_;
        triggerPrice = triggerPrice_;
        SYSTEM.subscribe(
            ORIGIN_CHAIN_ID,
            feed_,
            uint256(PRICE_UPDATED_TOPIC),
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );
    }

    // ---- Reactive entry point -------------------------------------------

    /// @inheritdoc IReactive
    function react(LogRecord memory log_) external onlySystem {
        if (log_.topic0 != uint256(PRICE_UPDATED_TOPIC) || log_.opCode != 1) {
            return; // Not ours: fall through, never revert as a filter.
        }
        (int256 price,) = abi.decode(log_.data, (int256, uint256));
        if (price > triggerPrice) return;

        // Hard floor first, before any dedup: at or below the floor the
        // position closes with no AI review at all. This is the safety
        // fallback for "no verdict ever arrives" — a dead agent, a stuck
        // request, none of it matters once the price is this low.
        if (hardFloorPrice != 0 && price <= hardFloorPrice) {
            uint256 liveId = pendingRequestOf[watchedUser];
            if (liveId != 0) {
                requests[liveId].pending = false;
                pendingRequestOf[watchedUser] = 0;
            }
            emit HardFloorTriggered(watchedUser, price, liveId);
            _requestClose(liveId, watchedUser, 2, bytes32(0));
            return;
        }

        // Dedup: one live request per user. A pending, unexpired request
        // swallows further ticks. An expired one is cleared here so a
        // fresh request can open on this tick (its late verdict, if one
        // ever arrives, will find nothing pending and revert).
        uint256 existingId = pendingRequestOf[watchedUser];
        if (existingId != 0) {
            ReviewRequest storage existing = requests[existingId];
            if (!existing.pending) {
                pendingRequestOf[watchedUser] = 0; // stale pointer; drop it
            } else if (block.timestamp <= existing.requestedAt + VERDICT_TTL) {
                return; // live request: swallow this tick
            } else {
                existing.pending = false;
                pendingRequestOf[watchedUser] = 0;
                emit VerdictIgnored(existingId, "expired");
            }
        }

        uint256 requestId = nextRequestId++;
        requests[requestId] = ReviewRequest({
            user: watchedUser,
            priceAtTrigger: price,
            requestedAt: block.timestamp,
            pending: true,
            verdict: Verdict.None,
            confidence: 0,
            reasonHash: bytes32(0)
        });
        pendingRequestOf[watchedUser] = requestId;
        emit AiReviewRequested(requestId, watchedUser, price, triggerPrice);
    }

    // ---- AI verdict intake ----------------------------------------------

    /// @notice Called by the off-chain AI agent after it evaluates a
    ///         review request. A confident CLOSE requests the closing
    ///         callback to the vault on Base Sepolia.
    /// @param reasonHash_ hash of the model's written reason (audit trail;
    ///        the full text lives in the agent log / docs/loop-evidence.md).
    function submitVerdict(uint256 requestId_, Verdict verdict_, uint8 confidence_, bytes32 reasonHash_)
        external
    {
        require(msg.sender == aiAgent, "not ai agent");
        ReviewRequest storage r = requests[requestId_];
        require(r.pending, "no pending request");
        if (block.timestamp > r.requestedAt + VERDICT_TTL) {
            r.pending = false;
            if (pendingRequestOf[r.user] == requestId_) {
                pendingRequestOf[r.user] = 0;
            }
            emit VerdictIgnored(requestId_, "expired");
            return;
        }
        r.pending = false;
        if (pendingRequestOf[r.user] == requestId_) {
            pendingRequestOf[r.user] = 0;
        }
        r.verdict = verdict_;
        r.confidence = confidence_;
        r.reasonHash = reasonHash_;
        emit VerdictAccepted(requestId_, verdict_, confidence_);

        if (verdict_ == Verdict.Close && confidence_ >= minConfidence) {
            _requestClose(requestId_, r.user, 1, reasonHash_);
        } else if (verdict_ == Verdict.ClosePartial && confidence_ >= minConfidence) {
            _requestPartialClose(requestId_, r.user, partialBps, reasonHash_);
        }
        // HOLD, and any verdict below minConfidence, end here: the
        // request is resolved and no callback is requested. If the price
        // keeps falling, the hard floor in react() is the fallback that
        // closes the position without the AI.
    }

    function _requestPartialClose(uint256 requestId_, address user_, uint16 bps_, bytes32 evidenceHash_)
        internal
    {
        require(recipient != address(0), "recipient not set");
        bytes memory payload = abi.encodeWithSignature(
            "emergencyClosePartial(address,address,uint16,uint8,bytes32)",
            address(0), // placeholder: proxy overwrites with this contract
            user_,
            bps_,
            uint8(3), // reasonCode 3 = AI verdict CLOSE_PARTIAL
            evidenceHash_
        );
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DESTINATION_CHAIN_ID,
                recipient: recipient,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: payload
            })
        );
        emit PartialCloseCallbackRequested(requestId_, user_, bps_);
    }

    function _requestClose(uint256 requestId_, address user_, uint8 reasonCode_, bytes32 evidenceHash_)
        internal
    {
        require(recipient != address(0), "recipient not set");
        bytes memory payload = abi.encodeWithSignature(
            "emergencyClose(address,address,uint8,bytes32)",
            address(0), // placeholder: proxy overwrites with this contract
            user_,
            reasonCode_,
            evidenceHash_
        );
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DESTINATION_CHAIN_ID,
                recipient: recipient,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: payload
            })
        );
        emit CloseCallbackRequested(requestId_, user_);
    }

    // ---- Owner administration -------------------------------------------

    function setRecipient(address recipient_) external onlyOwner {
        recipient = recipient_;
    }

    function setAiAgent(address aiAgent_) external onlyOwner {
        aiAgent = aiAgent_;
    }

    function setPolicy(address watchedUser_, int256 triggerPrice_) external onlyOwner {
        watchedUser = watchedUser_;
        triggerPrice = triggerPrice_;
    }

    function setMinConfidence(uint8 minConfidence_) external onlyOwner {
        minConfidence = minConfidence_;
    }

    /// @notice Sets the hard floor: at or below this price, react()
    ///         closes the position with no AI review (reasonCode 2).
    ///         Zero disables the floor. Must sit below the trigger.
    function setHardFloor(int256 hardFloorPrice_) external onlyOwner {
        require(hardFloorPrice_ == 0 || hardFloorPrice_ < triggerPrice, "floor must be below trigger");
        hardFloorPrice = hardFloorPrice_;
    }

    /// @notice Share of collateral a confident CLOSE_PARTIAL releases,
    ///         in basis points (5000 = half). The rest stays locked and
    ///         the position stays open.
    function setPartialBps(uint16 partialBps_) external onlyOwner {
        require(partialBps_ > 0 && partialBps_ < 10_000, "bps out of range");
        partialBps = partialBps_;
    }

    /// @notice Settles outstanding debt from this contract's own balance.
    function coverDebt() external {
        _coverDebt();
    }
}
