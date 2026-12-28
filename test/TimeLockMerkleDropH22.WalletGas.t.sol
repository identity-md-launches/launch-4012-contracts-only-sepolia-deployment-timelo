// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH22} from "../src/TimeLockMerkleDropH22.sol";
import {MerkleFixture} from "./TimeLockMerkleDropH22.MerkleFixture.sol";
import {WalletGas} from "./WalletGas.sol";

/// @dev Uses about a million gas. The 1/64 a caller keeps is then enough to finish the sweep after the
///      recipient ran out, so a vault that ignored that failure would return normally with nothing paid.
contract BookkeepingReceiver {
    event Booked(uint256 amount);

    uint256[] private _amounts;

    receive() external payable {
        for (uint256 i; i < 40; ++i) {
            _amounts.push(msg.value + i);
        }
        emit Booked(msg.value);
    }
}

/// @notice `sweepAfterExpiry` looks at the result of a call it forwards gas to, so it could have been
///         written to skip at the gas `eth_estimateGas` returns. Every sent function is checked.
contract TimeLockMerkleDropH22WalletGasTest is WalletGas, MerkleFixture {
    function _sweep(address to) private view returns (bytes memory) {
        return abi.encodeCall(drop.sweepAfterExpiry, (payable(to)));
    }

    function test_sweepToAnAccount() public {
        vm.deal(address(drop), 3 ether);
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweep(makeAddr("never seen before")));
        vm.deal(bob, 1);
        assertSameAtWalletGas(OWNER, address(drop), _sweep(bob));
    }

    function test_sweepToAContractThatNeedsMuchGas() public {
        BookkeepingReceiver receiver = new BookkeepingReceiver();
        vm.deal(address(drop), 3 ether);
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweep(address(receiver)));
    }

    function test_sweepOfNothing() public {
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweep(bob));
    }

    function test_claimWithEmptyProof() public {
        vm.warp(UNLOCK);
        assertSameAtWalletGas(alice, address(drop), abi.encodeCall(drop.claim, (42, ROOT, new bytes32[](0))));
    }

    function test_claimWithLongProof() public {
        bytes32[] memory leaves = _leaves(4, 40);
        (bytes32 root, bytes32[] memory proof) = _tree(leaves, 7);
        TimeLockMerkleDropH22 vault = _vaultWithRoot(root);
        vm.warp(EXPIRY - 1);
        assertSameAtWalletGas(alice, address(vault), abi.encodeCall(vault.claim, (7, leaves[7], proof)));
    }

    function test_deposit() public {
        vm.deal(alice, 1 ether);
        assertSameAtWalletGas(alice, address(drop), 1 ether, "");
    }

    /// @notice At any gas a sweep pays everything, or it reverts and moves nothing.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_sweepAtAnyGasIsAllOrNothing(uint256 gasLimit) public {
        BookkeepingReceiver receiver = new BookkeepingReceiver();
        vm.deal(address(drop), 3 ether);
        vm.warp(EXPIRY);
        bytes memory data = _sweep(address(receiver));
        gasLimit = bound(gasLimit, 0, 1_500_000);
        vm.prank(OWNER);
        (bool ok,) = address(drop).call{gas: gasLimit}(data);
        assertEq(address(receiver).balance, ok ? 3 ether : 0);
        assertEq(address(drop).balance, ok ? 0 : 3 ether);
        // The guard is not left closed by a sweep that ran out of gas.
        if (!ok) {
            vm.prank(OWNER);
            drop.sweepAfterExpiry(payable(address(receiver)));
            assertEq(address(receiver).balance, 3 ether);
        }
    }
}
