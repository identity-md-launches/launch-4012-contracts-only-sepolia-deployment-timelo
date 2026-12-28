# Vendored dependencies

All files below are ordinary repository files. Nothing is fetched at build or
test time. `remappings.txt` resolves imports locally. Upstream files are
unmodified; `DEPENDENCIES.sha256` records their exact SHA-256 digests.

| Dependency | Pinned release | Included files | License |
| --- | --- | --- | --- |
| OpenZeppelin Contracts | `v5.0.2` | `contracts/utils/cryptography/MerkleProof.sol`, `contracts/utils/ReentrancyGuard.sol`, `LICENSE` | MIT |
| forge-std | `v1.9.7` | All upstream `src/**/*.sol`, `LICENSE-MIT`, `LICENSE-APACHE` | MIT or Apache-2.0 |

The two production OpenZeppelin files are self-contained and use Solidity
`^0.8.20`, compatible with the project's exact `0.8.24` compiler. MerkleProof
functions used by the vault are internal and inlined. ReentrancyGuard is an
abstract base with storage-based protection. Neither requires a deployed library
or a separate contract. forge-std is used only by tests.

Upstream sources:

- [OpenZeppelin MerkleProof v5.0.2](https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v5.0.2/contracts/utils/cryptography/MerkleProof.sol)
- [OpenZeppelin ReentrancyGuard v5.0.2](https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v5.0.2/contracts/utils/ReentrancyGuard.sol)
- [OpenZeppelin license](https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v5.0.2/LICENSE)
- [forge-std v1.9.7 source archive](https://codeload.github.com/foundry-rs/forge-std/tar.gz/refs/tags/v1.9.7)

The forge-std archive SHA-256 was
`45157353ab49eab01d294565866731e599b32401757229689ee459aa26b7ee94`.
Only the selected source and license files are delivered, not the archive.

To check the local copies:

```sh
sha256sum --check DEPENDENCIES.sha256
```
