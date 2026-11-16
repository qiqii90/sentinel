// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Phase-2 test plan (forge test):
// - MockPriceFeed: setPrice emits PriceUpdated with matching data payload.
// - SentinelVault: openPosition/closePosition accounting; emergencyClose
//   reverts for a direct caller, for a proxy caller with the wrong
//   injected sender, and succeeds only via the real proxy path (mocked).
// - SentinelReactive: react() driven by a fabricated LogRecord from a mock
//   system caller opens exactly one AiReviewRequested; a second price tick
//   while pending opens none; submitVerdict from a non-agent reverts;
//   expired verdict is ignored; CLOSE below minConfidence requests no
//   callback; confident CLOSE produces a CallbackRequest on SYSTEM (mock).
//
// A MockSystemContract stand-in for ISystemContract is needed because
// SYSTEM is a hardcoded constant (0x8888...8888): tests etch the mock at
// that address with vm.etch, the same approach the library's own
// examples use for system-contract doubles.
contract SentinelTestPlaceholder {
    // Intentionally empty until phase 2.
}
