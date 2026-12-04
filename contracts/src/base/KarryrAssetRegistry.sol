// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title KarryrAssetRegistry — the issuer desk's list of supported tokenized securities.
/// @notice KARRYR runs one KarryrRegister per asset (a Register is close to the 24,576-byte contract limit, so
///         assets are isolated rather than multiplexed: one asset's corporate action can never touch another's
///         accounting). This registry, on the issuer chain, is the single index of every supported asset and its
///         per-chain contracts, so apps and integrators discover them on-chain. Owner-managed; assets can be
///         registered and retired, never silently changed.
contract KarryrAssetRegistry {
    struct Asset {
        string symbol;
        address issuer; // KarryrIssuer (Base)
        address register; // KarryrRegister (Lasna)
        address stockA; // KarryrStock on chainA
        address stockB; // KarryrStock on chainB
        address payoutA;
        address payoutB;
        uint64 registeredAt;
        bool active;
    }

    address public immutable owner;
    uint256 public immutable chainA;
    uint256 public immutable chainB;
    Asset[] internal _assets;
    mapping(bytes32 => uint256) public idOfSymbol; // keccak(symbol) -> id + 1

    event AssetRegistered(uint256 indexed id, string symbol, address issuer, address register, address stockA, address stockB);
    event AssetRetired(uint256 indexed id, string symbol);

    error NotOwner();
    error DuplicateSymbol(string symbol);
    error BadAsset();
    error UnknownAsset(uint256 id);

    constructor(uint256 chainA_, uint256 chainB_) {
        owner = msg.sender;
        chainA = chainA_;
        chainB = chainB_;
    }

    function register(Asset calldata a) external returns (uint256 id) {
        if (msg.sender != owner) revert NotOwner();
        if (bytes(a.symbol).length == 0 || a.issuer == address(0) || a.register == address(0) || a.stockA == address(0)) {
            revert BadAsset();
        }
        bytes32 k = keccak256(bytes(a.symbol));
        if (idOfSymbol[k] != 0) revert DuplicateSymbol(a.symbol);
        id = _assets.length;
        _assets.push(a);
        _assets[id].registeredAt = uint64(block.timestamp);
        _assets[id].active = true;
        idOfSymbol[k] = id + 1;
        emit AssetRegistered(id, a.symbol, a.issuer, a.register, a.stockA, a.stockB);
    }

    function retire(uint256 id) external {
        if (msg.sender != owner) revert NotOwner();
        if (id >= _assets.length) revert UnknownAsset(id);
        _assets[id].active = false;
        emit AssetRetired(id, _assets[id].symbol);
    }

    function assetCount() external view returns (uint256) {
        return _assets.length;
    }

    function asset(uint256 id) external view returns (Asset memory) {
        if (id >= _assets.length) revert UnknownAsset(id);
        return _assets[id];
    }

    function assets() external view returns (Asset[] memory) {
        return _assets;
    }
}
