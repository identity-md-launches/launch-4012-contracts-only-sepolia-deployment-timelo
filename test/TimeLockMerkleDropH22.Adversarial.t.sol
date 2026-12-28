// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {TimeLockMerkleDropH22Base} from "./TimeLockMerkleDropH22.Base.sol";

/// @dev Receives a sweep and, inside it, tries to claim, to sweep again, and sends part of it back.
contract MeddlingReceiver {
    TimeLockMerkleDropH22 private immutable _drop;
    bytes4 public claimError;
    bytes4 public sweepError;

    constructor(TimeLockMerkleDropH22 drop_) {
        _drop = drop_;
    }

    receive() external payable {
        try _drop.claim(9, _drop.MERKLE_ROOT(), new bytes32[](0)) {}
        catch (bytes memory reason) {
            claimError = bytes4(reason);
        }
        try _drop.sweepAfterExpiry(payable(address(this))) {}
        catch (bytes memory reason) {
            sweepError = bytes4(reason);
        }
        (bool ok,) = address(_drop).call{value: msg.value / 4}("");
        require(ok, "deposit during a sweep refused");
    }
}

contract Forcer {
    constructor(address payable target) payable {
        selfdestruct(target);
    }
}

/// @dev Has no receive function, so it cannot take ETH back; it may still claim.
contract ClaimingContract {
    function claim(TimeLockMerkleDropH22 drop, uint256 index) external {
        drop.claim(index, drop.MERKLE_ROOT(), new bytes32[](0));
    }
}

contract TimeLockMerkleDropH22AdversarialTest is TimeLockMerkleDropH22Base {
    /// @notice The brief asks for a packed bitmap. Seen from outside: two claims in one 256-index word
    ///         write one common slot, holding two set bits, and a claim in the next word does not.
    function test_claimsShareOneBitmapSlotPerWord() public {
        bytes32[] memory first = _writesOfClaim(3);
        bytes32[] memory second = _writesOfClaim(250);
        bytes32[] memory nextWord = _writesOfClaim(259);
        (uint256 common, bytes32 slot) = _common(first, second);
        assertEq(common, 1, "claims in one word must share exactly the bitmap slot");
        assertEq(uint256(vm.load(address(drop), slot)), (uint256(1) << 3) | (uint256(1) << 250));
        (common,) = _common(first, nextWord);
        assertEq(common, 0, "claims in different words must not share storage");
    }

    /// @notice One claim sets one index: no other index of its word, and not the same bit of the next.
    function test_oneClaimMarksNoOtherIndexOfItsWord() public {
        _claim(256 + 131, alice, UNLOCK);
        for (uint256 index; index < 768; ++index) {
            assertEq(drop.isClaimed(index), index == 256 + 131);
        }
    }

    function test_recipientCannotClaimOrSweepAgainDuringASweep() public {
        MeddlingReceiver receiver = new MeddlingReceiver(drop);
        vm.deal(address(drop), 4 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.claimError(), TimeLockMerkleDropH22.DropExpired.selector);
        assertEq(receiver.sweepError(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        _assertUnclaimed(9);

        // ETH sent back during the sweep is an ordinary deposit, and the next sweep takes it.
        assertEq(address(receiver).balance, 3 ether);
        assertEq(address(drop).balance, 1 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 1 ether);
    }

    function test_forcedEtherIsHeldThenSwept() public {
        vm.deal(address(this), 2 ether);
        vm.warp(UNLOCK);
        new Forcer{value: 2 ether}(payable(address(drop)));
        assertEq(address(drop).balance, 2 ether);
        _claim(1, alice, UNLOCK);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 2 ether);
    }

    /// @notice The claimant is the direct caller, never the transaction's origin.
    function test_contractCallerIsRecordedInsteadOfOrigin() public {
        ClaimingContract caller = new ClaimingContract();
        vm.warp(UNLOCK);
        vm.prank(alice, alice);
        caller.claim(drop, 5);
        _assertRecord(5, address(caller), ROOT, uint64(UNLOCK));
    }

    /// @notice A sweep is authorised by the direct caller: the owner as origin is not enough.
    function test_ownerAsOriginDoesNotAuthoriseASweep() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(alice, OWNER);
        vm.expectRevert(TimeLockMerkleDropH22.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
    }

    /// @notice Before expiry a bad recipient reports the time, and a stranger learns only that.
    function test_sweepErrorOrder() public {
        vm.warp(EXPIRY - 1);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH22.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(address(0)));
    }

    /// @notice The brief excludes pausing, upgrading, minting and any other admin function.
    function test_ownerHasNoOtherPower() public {
        bytes[14] memory calls = [
            abi.encodeWithSignature("pause()"),
            abi.encodeWithSignature("unpause()"),
            abi.encodeWithSignature("initialize()"),
            abi.encodeWithSignature("upgradeTo(address)", alice),
            abi.encodeWithSignature("upgradeToAndCall(address,bytes)", alice, ""),
            abi.encodeWithSignature("transferOwnership(address)", alice),
            abi.encodeWithSignature("renounceOwnership()"),
            abi.encodeWithSignature("setMerkleRoot(bytes32)", bytes32(0)),
            abi.encodeWithSignature("mint(address,uint256)", alice, 1),
            abi.encodeWithSignature("transfer(address,uint256)", alice, 0),
            abi.encodeWithSignature("approve(address,uint256)", alice, 0),
            abi.encodeWithSignature("withdraw()"),
            abi.encodeWithSignature("setFee(uint256)", 1),
            abi.encodeWithSignature("sweep(address)", alice)
        ];
        uint256[3] memory times = [UNLOCK - 1, UNLOCK, EXPIRY];
        for (uint256 t; t < times.length; ++t) {
            vm.warp(times[t]);
            for (uint256 i; i < calls.length; ++i) {
                vm.prank(OWNER);
                (bool ok,) = address(drop).call(calls[i]);
                assertFalse(ok, string(calls[i]));
            }
        }
    }

    /// @notice Only a plain transfer is accepted: a mistyped payable call keeps the sender's ETH.
    function testFuzz_etherWithUnknownCalldataIsRefused(bytes4 selector, bytes memory rest, uint96 amount)
        public
    {
        vm.assume(
            selector != drop.claim.selector && selector != drop.sweepAfterExpiry.selector
                && selector != drop.verifyLeaf.selector && selector != drop.claimRecord.selector
                && selector != drop.isClaimed.selector && selector != drop.isWindowOpen.selector
                && selector != drop.symbol.selector && selector != drop.totalSupply.selector
                && selector != drop.owner.selector && selector != drop.DROP_HOUR.selector
                && selector != drop.UNLOCK_AT.selector && selector != drop.EXPIRES_AT.selector
                && selector != drop.MERKLE_ROOT.selector
        );
        vm.deal(alice, amount);
        vm.prank(alice);
        (bool ok,) = address(drop).call{value: amount}(bytes.concat(selector, rest));
        assertFalse(ok);
        assertEq(alice.balance, amount);
        assertEq(address(drop).balance, 0);
    }

    function _writesOfClaim(uint256 index) private returns (bytes32[] memory writes) {
        vm.record();
        _claim(index, alice, UNLOCK);
        (, writes) = vm.accesses(address(drop));
        assertGt(writes.length, 1);
    }

    function _common(bytes32[] memory a, bytes32[] memory b)
        private
        pure
        returns (uint256 count, bytes32 slot)
    {
        for (uint256 i; i < a.length; ++i) {
            for (uint256 j; j < b.length; ++j) {
                if (a[i] == b[j]) {
                    ++count;
                    slot = a[i];
                }
            }
        }
    }
}
