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
    uint8 public minConfidence = 70; // CLOSE needs at least this
    uint256 public nextRequestId = 1;
    mapping(uint256 => ReviewRequest) public requests;

    address private immutable _feed;

    // ---- Events ----------------------------------------------------------

    event AiReviewRequested(
        uint256 indexed requestId, address indexed user, int256 price, int256 triggerPrice
    );
    event VerdictAccepted(uint256 indexed requestId, Verdict verdict, uint8 confidence);
    event VerdictIgnored(uint256 indexed requestId, string why);
    event CloseCallbackRequested(uint256 indexed requestId, address indexed user);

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
        // TODO(phase-2): skip if a request is already pending for the user.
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
            emit VerdictIgnored(requestId_, "expired");
            return;
        }
        r.pending = false;
        r.verdict = verdict_;
        r.confidence = confidence_;
        r.reasonHash = reasonHash_;
        emit VerdictAccepted(requestId_, verdict_, confidence_);

        if (verdict_ == Verdict.Close && confidence_ >= minConfidence) {
            _requestClose(requestId_, r.user, 1, reasonHash_);
        }
        // TODO(phase-2): ClosePartial path (partial collateral release)
        // and the hard-floor fallback if no verdict ever arrives.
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

    /// @notice Settles outstanding debt from this contract's own balance.
    function coverDebt() external {
        _coverDebt();
    }
}
