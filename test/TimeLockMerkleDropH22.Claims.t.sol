// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {TimeLockMerkleDropH22Base} from "./TimeLockMerkleDropH22.Base.sol";

contract TimeLockMerkleDropH22ClaimsTest is TimeLockMerkleDropH22Base {
    function test_metadataAndConstants() public view {
        assertEq(drop.symbol(), "TLMD22");
        assertEq(drop.totalSupply(), 0);
        assertEq(drop.DROP_HOUR(), 22);
        assertEq(drop.UNLOCK_AT(), UNLOCK);
        assertEq(drop.EXPIRES_AT(), EXPIRY);
        assertEq(drop.EXPIRES_AT() - drop.UNLOCK_AT(), 86_400);
        assertEq(drop.MERKLE_ROOT(), ROOT);
        assertEq(drop.owner(), OWNER);
        _assertUnclaimed(0);
        _assertUnclaimed(type(uint256).max);
    }

    function test_windowBoundaries() public {
        vm.warp(UNLOCK - 1);
        assertFalse(drop.isWindowOpen());
        vm.warp(UNLOCK);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY - 1);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY);
        assertFalse(drop.isWindowOpen());
        vm.warp(type(uint256).max);
        assertFalse(drop.isWindowOpen());
    }

    function test_revertOneSecondBeforeUnlock() public {
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetUnlocked.selector);
        drop.claim(0, ROOT, new bytes32[](0));
        _assertUnclaimed(0);
    }

    function test_claimExactlyAtUnlockEmitsAndStoresRecord() public {
        vm.warp(UNLOCK);
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(22, 42, alice, ROOT, uint64(UNLOCK));
        vm.prank(alice);
        drop.claim(42, ROOT, new bytes32[](0));
        assertTrue(drop.isClaimed(42));
        _assertRecord(42, alice, ROOT, uint64(UNLOCK));
    }

    function test_claimOneSecondBeforeExpiry() public {
        _claim(255, bob, EXPIRY - 1);
        assertTrue(drop.isClaimed(255));
        _assertRecord(255, bob, ROOT, uint64(EXPIRY - 1));
    }

    function test_revertExactlyAtExpiry() public {
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH22.DropExpired.selector);
        drop.claim(0, ROOT, new bytes32[](0));
        _assertUnclaimed(0);
    }

    function test_duplicateCannotOverwriteOriginalClaimantOrTimestamp() public {
        _claim(42, alice, UNLOCK);
        vm.warp(UNLOCK + 1);
        vm.prank(bob);
        vm.expectRevert(TimeLockMerkleDropH22.AlreadyClaimed.selector);
        drop.claim(42, ROOT, new bytes32[](0));
        _assertRecord(42, alice, ROOT, uint64(UNLOCK));
    }

    function test_invalidProofLeavesIndexAvailableForValidClaim() public {
        vm.warp(UNLOCK);
        vm.recordLogs();
        vm.expectRevert(TimeLockMerkleDropH22.InvalidProof.selector);
        drop.claim(42, bytes32(0), new bytes32[](0));
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnclaimed(42);
        _claim(42, alice, UNLOCK);
        _assertRecord(42, alice, ROOT, uint64(UNLOCK));
    }

    function test_nonemptyInvalidProofRevertsWithoutMutation() public {
        bytes32[] memory proof = new bytes32[](2);
        proof[0] = keccak256("invalid sibling 0");
        proof[1] = keccak256("invalid sibling 1");
        vm.warp(UNLOCK);
        assertFalse(drop.verifyLeaf(ROOT, proof));
        vm.expectRevert(TimeLockMerkleDropH22.InvalidProof.selector);
        drop.claim(10, ROOT, proof);
        _assertUnclaimed(10);
    }

    function test_errorPrecedenceTimeThenDuplicateThenProof() public {
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetUnlocked.selector);
        drop.claim(42, bytes32(0), new bytes32[](0));

        _claim(42, alice, UNLOCK);
        vm.expectRevert(TimeLockMerkleDropH22.AlreadyClaimed.selector);
        drop.claim(42, bytes32(0), new bytes32[](0));

        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetUnlocked.selector);
        drop.claim(42, bytes32(0), new bytes32[](0));

        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH22.DropExpired.selector);
        drop.claim(42, bytes32(0), new bytes32[](0));
        _assertRecord(42, alice, ROOT, uint64(UNLOCK));
    }

    function test_bitmapWordBoundariesAndMaximumIndex() public {
        uint256[7] memory indices = [uint256(0), 1, 254, 255, 256, 511, type(uint256).max];
        for (uint256 i; i < indices.length; ++i) {
            _assertUnclaimed(indices[i]);
            _claim(indices[i], alice, UNLOCK + i);
            for (uint256 j; j <= i; ++j) {
                assertTrue(drop.isClaimed(indices[j]));
                _assertRecord(indices[j], alice, ROOT, uint64(UNLOCK + j));
            }
        }
        _assertUnclaimed(2);
        _assertUnclaimed(253);
        _assertUnclaimed(257);
        _assertUnclaimed(510);
        _assertUnclaimed(512);
        _assertUnclaimed(type(uint256).max - 1);
    }

    function test_rawLeafIsReusableAcrossIndicesAndCallers() public {
        _claim(0, alice, UNLOCK);
        _claim(1, bob, UNLOCK);
        _claim(2, bob, UNLOCK);
        _assertRecord(0, alice, ROOT, uint64(UNLOCK));
        _assertRecord(1, bob, ROOT, uint64(UNLOCK));
        _assertRecord(2, bob, ROOT, uint64(UNLOCK));
    }

    function test_verifyLeafIndependentOfWindowAndClaimedState() public {
        assertTrue(drop.verifyLeaf(ROOT, new bytes32[](0)));
        assertFalse(drop.verifyLeaf(bytes32(0), new bytes32[](0)));
        _claim(0, alice, UNLOCK);
        assertTrue(drop.verifyLeaf(ROOT, new bytes32[](0)));
        vm.warp(EXPIRY);
        assertTrue(drop.verifyLeaf(ROOT, new bytes32[](0)));
        _assertRecord(0, alice, ROOT, uint64(UNLOCK));
    }

    function test_claimDoesNotPayOutOrMint() public {
        vm.deal(address(drop), 3 ether);
        vm.deal(alice, 1 ether);
        _claim(42, alice, UNLOCK);
        assertEq(address(drop).balance, 3 ether);
        assertEq(alice.balance, 1 ether);
        assertEq(drop.totalSupply(), 0);
    }

    function test_claimRejectsAttachedEther() public {
        vm.warp(UNLOCK);
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool success,) =
            address(drop).call{value: 1 wei}(abi.encodeCall(drop.claim, (42, ROOT, new bytes32[](0))));
        assertFalse(success);
        _assertUnclaimed(42);
        assertEq(address(drop).balance, 0);
    }

    function testFuzz_successAnywhereInWindow(uint256 index, address caller, uint32 offset) public {
        vm.assume(caller != address(0));
        uint256 timestamp = UNLOCK + bound(offset, 0, 86_399);
        _claim(index, caller, timestamp);
        assertTrue(drop.isClaimed(index));
        _assertRecord(index, caller, ROOT, uint64(timestamp));
        _assertUnclaimed(index ^ 1);
        _assertUnclaimed(index ^ 256);
        vm.expectRevert(TimeLockMerkleDropH22.AlreadyClaimed.selector);
        drop.claim(index, ROOT, new bytes32[](0));
    }

    function testFuzz_distinctIndicesDoNotAlias(uint256 first, uint256 second) public {
        vm.assume(first != second);
        _claim(first, alice, UNLOCK);
        _assertUnclaimed(second);
        _claim(second, bob, UNLOCK + 1);
        _assertRecord(first, alice, ROOT, uint64(UNLOCK));
        _assertRecord(second, bob, ROOT, uint64(UNLOCK + 1));
        assertTrue(drop.isClaimed(first));
        assertTrue(drop.isClaimed(second));
    }

    function testFuzz_claimBeforeUnlockReverts(uint256 timestamp, uint256 index) public {
        timestamp = bound(timestamp, 0, UNLOCK - 1);
        vm.warp(timestamp);
        assertFalse(drop.isWindowOpen());
        vm.expectRevert(TimeLockMerkleDropH22.NotYetUnlocked.selector);
        drop.claim(index, ROOT, new bytes32[](0));
        _assertUnclaimed(index);
    }

    function testFuzz_claimAfterExpiryReverts(uint256 timestamp, uint256 index) public {
        timestamp = bound(timestamp, EXPIRY, type(uint256).max);
        vm.warp(timestamp);
        assertFalse(drop.isWindowOpen());
        vm.expectRevert(TimeLockMerkleDropH22.DropExpired.selector);
        drop.claim(index, ROOT, new bytes32[](0));
        _assertUnclaimed(index);
    }

    function testFuzz_wrongLeafWithEmptyProofFails(bytes32 leaf, uint256 index) public {
        vm.assume(leaf != ROOT);
        vm.warp(UNLOCK);
        assertFalse(drop.verifyLeaf(leaf, new bytes32[](0)));
        vm.expectRevert(TimeLockMerkleDropH22.InvalidProof.selector);
        drop.claim(index, leaf, new bytes32[](0));
        _assertUnclaimed(index);
    }

    function testFuzz_verifyLeafMatchesSortedPairCalculation(bytes32 leaf, bytes32[] memory proof)
        public
        view
    {
        bytes32 computed = leaf;
        for (uint256 i; i < proof.length; ++i) {
            bytes32 sibling = proof[i];
            computed = computed < sibling
                ? keccak256(abi.encode(computed, sibling))
                : keccak256(abi.encode(sibling, computed));
        }
        assertEq(drop.verifyLeaf(leaf, proof), computed == ROOT);
    }
}
