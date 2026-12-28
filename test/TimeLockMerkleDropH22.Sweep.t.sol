// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {TimeLockMerkleDropH22Base} from "./TimeLockMerkleDropH22.Base.sol";

contract RejectingReceiver {
    receive() external payable {
        revert("receiver refused ETH");
    }
}

contract RecordingReceiver {
    uint256 public received;
    uint256 public calls;

    receive() external payable {
        received += msg.value;
        ++calls;
    }
}

/// @dev Test-only receiver installed at the fixed owner address so a nested call passes onlyOwner.
contract ReentrantOwnerReceiver {
    TimeLockMerkleDropH22 private immutable _drop;
    address payable private immutable _recipient;
    bool public attempted;
    bool public nestedSucceeded;
    bytes4 public nestedError;

    constructor(TimeLockMerkleDropH22 drop_, address payable recipient_) {
        _drop = drop_;
        _recipient = recipient_;
    }

    receive() external payable {
        attempted = true;
        (bool success, bytes memory result) =
            address(_drop).call(abi.encodeCall(_drop.sweepAfterExpiry, (_recipient)));
        nestedSucceeded = success;
        if (result.length >= 4) nestedError = bytes4(result);
    }
}

contract TimeLockMerkleDropH22SweepTest is TimeLockMerkleDropH22Base {
    function test_optionalEtherAcceptedBeforeDuringAndAfterWindow() public {
        vm.deal(alice, 3 ether);
        uint256[3] memory timestamps = [uint256(0), UNLOCK, EXPIRY];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(alice);
            (bool success,) = address(drop).call{value: 1 ether}("");
            assertTrue(success);
            assertEq(address(drop).balance, (i + 1) * 1 ether);
        }
        _assertUnclaimed(0);
        assertEq(drop.totalSupply(), 0);
    }

    function test_ownerCannotSweepOneSecondBeforeExpiry() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY - 1);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
        assertEq(alice.balance, 0);
    }

    function test_ownerSweepsExactlyAtExpiryAndPreservesClaimRecords() public {
        _claim(42, alice, UNLOCK);
        vm.deal(address(drop), 3 ether);
        vm.warp(EXPIRY);
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(bob, 3 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, 3 ether);
        assertTrue(drop.isClaimed(42));
        _assertRecord(42, alice, ROOT, uint64(UNLOCK));
    }

    function test_nonOwnerCannotSweepAtExpiry() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH22.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
    }

    function test_zeroAndSelfRecipientsRejected() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.startPrank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH22.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH22.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(drop)));
        vm.stopPrank();
        assertEq(address(drop).balance, 1 ether);
    }

    function test_rejectedTransferRollsBackAndOwnerCanRetry() public {
        RejectingReceiver receiver = new RejectingReceiver();
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH22.SweepFailed.selector);
        drop.sweepAfterExpiry(payable(address(receiver)));
        // The event is not checked with vm.recordLogs: forge 1.8 also records logs of reverted frames,
        // which the EVM discards. The revert asserted above is what removes it on chain.
        assertEq(address(drop).balance, 1 ether);
        assertEq(address(receiver).balance, 0);

        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, 1 ether);
    }

    function test_contractRecipientCanUseMoreThanTransferStipend() public {
        RecordingReceiver receiver = new RecordingReceiver();
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 1 ether);
        assertEq(receiver.calls(), 1);
        assertEq(address(drop).balance, 0);
    }

    function test_zeroBalanceSweepAndLaterDepositsCanBeSwept() public {
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 0);

        vm.deal(alice, 2 ether);
        for (uint256 i; i < 2; ++i) {
            vm.prank(alice);
            (bool success,) = address(drop).call{value: 1 ether}("");
            assertTrue(success);
            vm.prank(OWNER);
            drop.sweepAfterExpiry(payable(bob));
            assertEq(address(drop).balance, 0);
        }
        assertEq(bob.balance, 2 ether);
    }

    function test_guardBlocksReentrantSweepFromAuthorizedOwner() public {
        ReentrantOwnerReceiver implementation = new ReentrantOwnerReceiver(drop, payable(bob));
        vm.etch(OWNER, address(implementation).code);
        ReentrantOwnerReceiver receiver = ReentrantOwnerReceiver(payable(OWNER));
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(OWNER));
        assertTrue(receiver.attempted());
        assertFalse(receiver.nestedSucceeded());
        assertEq(receiver.nestedError(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertEq(OWNER.balance, 1 ether);
        assertEq(bob.balance, 0);
        assertEq(address(drop).balance, 0);

        // The guard resets after the outer call, allowing subsequent legitimate sweeps.
        vm.deal(address(drop), 2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 2 ether);
    }

    function testFuzz_ownerCannotSweepBeforeExpiry(uint256 timestamp, uint96 amount) public {
        timestamp = bound(timestamp, 0, EXPIRY - 1);
        vm.deal(address(drop), amount);
        vm.warp(timestamp);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
        assertEq(bob.balance, 0);
    }

    function testFuzz_nonOwnerCannotSweep(address caller, uint256 timestamp, uint96 amount) public {
        vm.assume(caller != OWNER);
        vm.deal(address(drop), amount);
        vm.warp(timestamp);
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH22.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
        assertEq(bob.balance, 0);
    }

    function testFuzz_sweepAfterExpiryConservesBalance(uint256 timestamp, uint96 amount) public {
        timestamp = bound(timestamp, EXPIRY, type(uint256).max);
        vm.deal(address(drop), amount);
        vm.warp(timestamp);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, amount);
        assertEq(address(drop).balance, 0);
        assertEq(drop.totalSupply(), 0);
    }
}
