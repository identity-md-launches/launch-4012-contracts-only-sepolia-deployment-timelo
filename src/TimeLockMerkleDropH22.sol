// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title TimeLockMerkleDropH22
/// @notice Hour 22 of the cee.wtf Secret Santa hourly drop: a record-only, time-locked claim vault.
/// @dev Raw leaves are supplied by callers. Verification does not bind a leaf to an index or address.
///      In particular, MERKLE_ROOT with an empty proof is valid under MerkleProof.verify.
contract TimeLockMerkleDropH22 is ReentrancyGuard {
    uint8 public constant DROP_HOUR = 22;
    uint256 public constant UNLOCK_AT = 1_798_729_200;
    uint256 public constant EXPIRES_AT = 1_798_815_600;
    bytes32 public constant MERKLE_ROOT = 0x8070c0dfd46d59574bc398927a87ba039048cf3c9df79f4aba694330a20e5fc7;

    /// @notice The launch owner supplied in the brief, independent of the deploying factory or caller.
    /// @dev This role is fixed and only authorizes native ETH sweeps after expiry.
    address public constant owner = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct ClaimRecord {
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    mapping(uint256 wordIndex => uint256 bits) private _claimedBitmap;
    mapping(uint256 index => ClaimRecord record) private _claimRecords;

    error NotYetUnlocked();
    error DropExpired();
    error AlreadyClaimed();
    error InvalidProof();
    error Unauthorized();
    error NotYetExpired();
    error InvalidRecipient();
    error SweepFailed();

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event SweptAfterExpiry(address indexed to, uint256 amount);

    /// @notice Zero arguments; deployment is valid at every block timestamp, including after expiry.
    constructor() {}

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @notice Accepts optional native ETH. Deposits create no claim payout or refund entitlement.
    receive() external payable {}

    function symbol() external pure returns (string memory) {
        return "TLMD22";
    }

    /// @notice Compatibility metadata only; this contract is not a token.
    function totalSupply() external pure returns (uint256) {
        return 0;
    }

    function isWindowOpen() external view returns (bool) {
        return block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT;
    }

    function isClaimed(uint256 index) public view returns (bool) {
        return (_claimedBitmap[index >> 8] & (uint256(1) << (index & 255))) != 0;
    }

    /// @notice Unclaimed indices return (address(0), bytes32(0), 0).
    function claimRecord(uint256 index)
        external
        view
        returns (address claimant, bytes32 leaf, uint64 claimedAt)
    {
        ClaimRecord storage record = _claimRecords[index];
        return (record.claimant, record.leaf, record.claimedAt);
    }

    /// @notice Verifies sorted-pair Merkle membership independently of the window and claim state.
    function verifyLeaf(bytes32 leaf, bytes32[] calldata proof) external pure returns (bool) {
        return MerkleProof.verify(proof, MERKLE_ROOT, leaf);
    }

    /// @notice Records the first successful caller for an index during [UNLOCK_AT, EXPIRES_AT).
    /// @dev Error precedence is time, duplicate index, then proof. No ETH or tokens are paid out.
    function claim(uint256 index, bytes32 leaf, bytes32[] calldata proof) external {
        if (block.timestamp < UNLOCK_AT) revert NotYetUnlocked();
        if (block.timestamp >= EXPIRES_AT) revert DropExpired();
        if (isClaimed(index)) revert AlreadyClaimed();
        if (!MerkleProof.verify(proof, MERKLE_ROOT, leaf)) revert InvalidProof();

        _claimedBitmap[index >> 8] |= uint256(1) << (index & 255);
        // The successful claim window is bounded below 2**64, so this cast cannot truncate.
        uint64 claimedAt = uint64(block.timestamp);
        _claimRecords[index] = ClaimRecord({claimant: msg.sender, claimedAt: claimedAt, leaf: leaf});

        emit DropClaimed(DROP_HOUR, index, msg.sender, leaf, claimedAt);
    }

    /// @notice Sends the entire optional native ETH balance to a recipient, only at or after expiry.
    /// @dev Rejects the zero address and this vault. A failed transfer reverts the entire sweep.
    function sweepAfterExpiry(address payable to) external nonReentrant onlyOwner {
        if (block.timestamp < EXPIRES_AT) revert NotYetExpired();
        if (to == address(0) || to == address(this)) revert InvalidRecipient();

        uint256 amount = address(this).balance;
        emit SweptAfterExpiry(to, amount);

        (bool success,) = to.call{value: amount}("");
        if (!success) revert SweepFailed();
    }
}
