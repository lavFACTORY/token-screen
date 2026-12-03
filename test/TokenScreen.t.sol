// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";

/// Screens one staking token against the chain the RPC points at, and reports the two things a
/// read-only call cannot show: the fee a transfer actually pays, and whether the burn address
/// accepts a transfer.
///
/// Both numbers come from balances before and after a real transfer, never from the value the
/// transfer returns, so a token that takes its fee inside the transfer body or lies about its
/// return value is still measured.
///
/// No holder is required. When HOLDER is unset, or the address it names holds less than one probe,
/// a fresh address is derived and funded through forge-std's deal, which locates the balanceOf slot
/// with stdStorage. A fee measured from a fabricated balance is the fee a new holder pays, which is
/// the case that matters for a depositor, and a token cannot make that number smaller by exempting
/// its own addresses, so the measurement errs towards a higher fee rather than a lower one. The
/// address that paid travels in ScreenProbe: the number is only as good as knowing who paid it.
///
/// The result leaves as an event, so no caller greps a human line. On forge 1.10 and later:
///   TOKEN=0x... forge test --match-contract TokenScreen --rpc-url robinhood -vv \
///     --json-file /tmp/screen.json --allow-failure
/// On 1.7.x, which has no --json-file, the same JSON is the payload of stdout:
///   TOKEN=0x... forge test --match-contract TokenScreen --rpc-url robinhood -vv \
///     --json --allow-failure > /tmp/screen.json
///
/// -vv is required, and not for the traces: below verbosity 2 forge clears the logs of every test
/// result before it serializes them, on 1.7.x in the serialization branch of
/// crates/forge/src/cmd/test/mod.rs and on 1.10.x in prepare_results_for_json. With -vv the events
/// are kept in `logs`.
///
/// The event is emitted by this contract from the test body, never by the token from inside a
/// transferred call, so isolation mode (FOUNDRY_ISOLATE defaults to true) and any log filtering
/// cannot drop it.
///
/// The test reports, it does not judge: no assertion fails on the token's behaviour, and a token
/// that cannot be measured at all ends as Skipped rather than as a pass.
///
/// Environment:
///   TOKEN   the token to screen (required)
///   HOLDER  an address that holds the token (optional)
contract TokenScreen is Test {
    /// Fees travel in basis points, the unit of the RESULT line.
    uint256 internal constant BPS = 10_000;
    /// The burn address ragequit pays its 5% to.
    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;
    /// Upper bound of one probe, so that amount * BPS cannot overflow and a maxTxAmount below the
    /// whole balance does not make the probe fail for the wrong reason.
    uint256 internal constant MAX_PROBE = 1e18;
    /// Below this a probe is meaningless: dust amounts make rounding look like a fee of 10000 bps.
    uint256 internal constant MIN_PROBE = 1e12;
    bytes4 internal constant TRANSFER = 0xa9059cbb;

    address internal token;
    address internal payer;
    /// True once the payer's balance was written by this test rather than found on chain.
    bool internal fabricated;

    /// feeBps is what the transfer cost, in basis points of the amount sent. burnOk is true when a
    /// transfer to 0x...dEaD went through.
    event ScreenResult(address indexed token, uint256 feeBps, bool burnOk);

    /// How the numbers above were obtained: which address paid, how much was sent, how much
    /// arrived, and whether the balance was fabricated.
    event ScreenProbe(
        address indexed token, address indexed payer, uint256 amount, uint256 received, bool fabricated
    );

    function setUp() public {
        token = vm.envAddress("TOKEN");
        payer = vm.envOr("HOLDER", address(0));
        if (payer == address(0)) payer = makeAddr("screenPayer");
    }

    function test_screen() public {
        if (!_fund(payer, MAX_PROBE * 2)) {
            // the balance of this token does not sit in a slot stdStorage can find, so no probe can
            // be paid for. Reporting nothing is the honest outcome: fee_bps stays unknown
            vm.skip(true);
            return;
        }

        uint256 amount = _balanceOf(payer) / 2;
        if (amount > MAX_PROBE) amount = MAX_PROBE;

        (uint256 sent, uint256 received) = _probeTransfer(makeAddr("screenReceiver"), amount);
        if (sent == 0) {
            // every candidate amount reverted: a blacklist, a pause, or a transfer gate
            vm.skip(true);
            return;
        }

        uint256 feeBps = received >= sent ? 0 : (sent - received) * BPS / sent;

        (bool burnOk, bool burnMeasured) = _probeBurn(sent);
        if (!burnMeasured) {
            // an unfunded probe must never be reported as the burn address refusing a transfer
            vm.skip(true);
            return;
        }

        emit ScreenProbe(token, payer, sent, received, fabricated);
        emit ScreenResult(token, feeBps, burnOk);
    }

    /// Sends `start` to `to`, and retries with a tenth of the amount when the token refuses, so that
    /// a maxTxAmount below the whole balance is not mistaken for a blocked transfer.
    /// Returns (0, 0) when no candidate amount went through.
    function _probeTransfer(address to, uint256 start) internal returns (uint256 sent, uint256 received) {
        uint256 candidate = start;
        while (candidate >= MIN_PROBE) {
            uint256 before = _balanceOf(to);
            if (_transfer(to, candidate)) {
                uint256 afterTransfer = _balanceOf(to);
                return (candidate, afterTransfer > before ? afterTransfer - before : 0);
            }
            candidate /= 10;
        }
        return (0, 0);
    }

    /// Returns (burnOk, measured) where measured is false when the probe could not be funded.
    function _probeBurn(uint256 amount) internal returns (bool burnOk, bool measured) {
        if (!_fund(payer, amount)) return (false, false);
        return (_transfer(DEAD, amount), true);
    }

    /// A raw transfer from the payer: a token that returns nothing (USDT) and a token that returns
    /// zero bytes of truth both land here, and anything but a true return counts as a refusal.
    function _transfer(address to, uint256 amount) internal returns (bool) {
        vm.prank(payer);
        (bool ok, bytes memory ret) = token.call(abi.encodeWithSelector(TRANSFER, to, amount));
        if (!ok) return false;
        if (ret.length == 32 && abi.decode(ret, (uint256)) == 0) return false;
        return true;
    }

    /// Makes sure `who` holds at least `need`. False means the balance cannot be established, which
    /// is the case for a token whose balanceOf is not backed by a discoverable mapping.
    function _fund(address who, uint256 need) internal returns (bool) {
        if (_balanceOf(who) >= need) return true;
        try this.dealTo(who, need) {} catch {
            return false;
        }
        fabricated = true;
        return _balanceOf(who) >= need;
    }

    /// An external wrapper on purpose: deal writes through vm.store and reverts when stdStorage
    /// cannot find the slot, and a revert in the same call frame cannot be caught.
    function dealTo(address who, uint256 amount) external {
        deal(token, who, amount);
    }

    function _balanceOf(address who) internal view returns (uint256) {
        return IERC20Min(token).balanceOf(who);
    }
}

interface IERC20Min {
    function balanceOf(address) external view returns (uint256);
}
