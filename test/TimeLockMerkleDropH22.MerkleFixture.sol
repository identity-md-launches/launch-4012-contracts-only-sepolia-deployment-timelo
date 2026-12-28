// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {TimeLockMerkleDropH22Base} from "./TimeLockMerkleDropH22.Base.sol";

/// @notice Builds sorted-pair Merkle trees, and vaults whose baked-in root is a tree built here.
/// @dev Nobody supplied the leaves behind the production root, so its only known valid input is the
///      root itself with an empty proof. That input cannot tell a vault that verifies proofs from one
///      that only compares `leaf == MERKLE_ROOT`. To reach a successful non-empty proof, `_vaultWithRoot`
///      takes the contract's real creation code and changes nothing in it but the 32-byte root constant.
abstract contract MerkleFixture is TimeLockMerkleDropH22Base {
    function _vaultWithRoot(bytes32 newRoot) internal returns (TimeLockMerkleDropH22 vault) {
        bytes memory code = type(TimeLockMerkleDropH22).creationCode;
        uint256 replaced;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 32), i))
            }
            if (word != ROOT) continue;
            assembly ("memory-safe") {
                mstore(add(add(code, 32), i), newRoot)
            }
            ++replaced;
        }
        assertGt(replaced, 0, "root constant not found in the creation code");
        address created;
        assembly ("memory-safe") {
            created := create(0, add(code, 32), mload(code))
        }
        assertTrue(created != address(0), "patched deployment failed");
        vault = TimeLockMerkleDropH22(payable(created));
        assertEq(vault.MERKLE_ROOT(), newRoot, "root not replaced");
    }

    function _leaves(uint256 seed, uint256 count) internal pure returns (bytes32[] memory leaves) {
        leaves = new bytes32[](count);
        for (uint256 i; i < count; ++i) {
            leaves[i] = keccak256(abi.encode("leaf", seed, i));
        }
    }

    /// @dev A node without a sibling moves up a level unchanged, as common tree generators do.
    function _tree(bytes32[] memory leaves, uint256 position)
        internal
        pure
        returns (bytes32 root, bytes32[] memory proof)
    {
        bytes32[] memory level = leaves;
        bytes32[] memory siblings = new bytes32[](256);
        uint256 depth;
        while (level.length > 1) {
            uint256 sibling = position ^ 1;
            if (sibling < level.length) siblings[depth++] = level[sibling];
            bytes32[] memory parents = new bytes32[]((level.length + 1) / 2);
            for (uint256 i; i < parents.length; ++i) {
                parents[i] = 2 * i + 1 < level.length ? _pair(level[2 * i], level[2 * i + 1]) : level[2 * i];
            }
            level = parents;
            position /= 2;
        }
        root = level[0];
        proof = new bytes32[](depth);
        for (uint256 i; i < depth; ++i) {
            proof[i] = siblings[i];
        }
    }

    function _pair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(bytes.concat(a, b)) : keccak256(bytes.concat(b, a));
    }
}
