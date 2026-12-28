// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {MerkleFixture} from "./TimeLockMerkleDropH22.MerkleFixture.sol";

/// @notice Non-empty proofs, on the production code with only its root constant replaced.
contract TimeLockMerkleDropH22ProofsTest is MerkleFixture {
    TimeLockMerkleDropH22 private vault;

    function _expectInvalid(uint256 index, bytes32 leaf, bytes32[] memory proof) private {
        assertFalse(vault.verifyLeaf(leaf, proof), "verifyLeaf accepted a bad proof");
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH22.InvalidProof.selector);
        vault.claim(index, leaf, proof);
        assertFalse(vault.isClaimed(index), "a rejected proof marked the index");
    }

    function test_everyLeafOfATreeClaimsWithItsOwnProof() public {
        bytes32[] memory leaves = _leaves(1, 5);
        (bytes32 root,) = _tree(leaves, 0);
        vault = _vaultWithRoot(root);
        vm.warp(UNLOCK);
        for (uint256 i; i < leaves.length; ++i) {
            (, bytes32[] memory proof) = _tree(leaves, i);
            assertGt(proof.length, 0);
            vm.expectEmit(true, true, true, true, address(vault));
            emit DropClaimed(22, i, alice, leaves[i], uint64(UNLOCK));
            vm.prank(alice);
            vault.claim(i, leaves[i], proof);
            (address claimant, bytes32 leaf, uint64 claimedAt) = vault.claimRecord(i);
            assertEq(claimant, alice);
            assertEq(leaf, leaves[i], "the record must hold the leaf, not the root");
            assertEq(claimedAt, UNLOCK);
        }
    }

    /// @notice The four time boundaries, with a proof that would otherwise be accepted.
    function test_validProofIsStillBoundByTheWindow() public {
        bytes32[] memory leaves = _leaves(2, 8);
        (bytes32 root, bytes32[] memory proof) = _tree(leaves, 3);
        vault = _vaultWithRoot(root);

        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH22.NotYetUnlocked.selector);
        vault.claim(3, leaves[3], proof);
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH22.DropExpired.selector);
        vault.claim(3, leaves[3], proof);
        assertFalse(vault.isClaimed(3));

        vm.warp(EXPIRY - 1);
        vm.prank(bob);
        vault.claim(3, leaves[3], proof);
        assertTrue(vault.isClaimed(3));
    }

    /// @notice The same caller repeating the same call is a duplicate too.
    function test_identicalCallTwiceReverts() public {
        bytes32[] memory leaves = _leaves(3, 4);
        (bytes32 root, bytes32[] memory proof) = _tree(leaves, 2);
        vault = _vaultWithRoot(root);
        vm.warp(UNLOCK);
        vm.startPrank(alice);
        vault.claim(2, leaves[2], proof);
        vm.expectRevert(TimeLockMerkleDropH22.AlreadyClaimed.selector);
        vault.claim(2, leaves[2], proof);
        vm.stopPrank();
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_onlyTheExactProofIsAccepted(
        uint256 seed,
        uint256 count,
        uint256 position,
        uint256 index,
        uint256 mutation
    ) public {
        count = bound(count, 2, 40);
        position = bound(position, 0, count - 1);
        bytes32[] memory leaves = _leaves(seed, count);
        (bytes32 root, bytes32[] memory proof) = _tree(leaves, position);
        vault = _vaultWithRoot(root);
        vm.warp(UNLOCK + mutation % 86_400);
        bytes32 leaf = leaves[position];
        bytes32 flip = bytes32(uint256(1) << (mutation & 255));

        // One wrong bit in the leaf.
        _expectInvalid(index, leaf ^ flip, proof);

        // One wrong bit in one sibling.
        uint256 at = (mutation >> 8) % proof.length;
        proof[at] ^= flip;
        _expectInvalid(index, leaf, proof);
        proof[at] ^= flip;

        // The last sibling missing, and one sibling too many.
        bytes32[] memory shorter = new bytes32[](proof.length - 1);
        bytes32[] memory longer = new bytes32[](proof.length + 1);
        for (uint256 i; i < proof.length; ++i) {
            if (i < shorter.length) shorter[i] = proof[i];
            longer[i] = proof[i];
        }
        _expectInvalid(index, leaf, shorter);
        _expectInvalid(index, leaf, longer);

        // Another leaf of the same tree under this leaf's proof.
        _expectInvalid(index, leaves[(position + 1) % count], proof);

        // The production root is nothing to this tree.
        _expectInvalid(index, ROOT, new bytes32[](0));

        // After every rejection the exact proof still works.
        assertTrue(vault.verifyLeaf(leaf, proof));
        vm.prank(bob);
        vault.claim(index, leaf, proof);
        (address claimant, bytes32 recorded, uint64 claimedAt) = vault.claimRecord(index);
        assertEq(claimant, bob);
        assertEq(recorded, leaf);
        assertEq(claimedAt, block.timestamp);
    }
}
