// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ClothingPassport
/// @notice NFT "clothing passport" for the Second-hand Clothing Online Superstore.
/// @dev Simplified, self-contained ERC-721-style implementation (no external
///      imports) for testnet demonstration. One token = one physical garment.
///      The token stores the photo hash taken at listing time, so a buyer can
///      check that the delivered item matches the listed photos. The hash does
///      NOT prove authenticity by itself; it only binds photos to the listing.
///      For production, replace this with OpenZeppelin ERC721 + ERC721URIStorage:
///        import the OpenZeppelin ERC721URIStorage extension instead.
contract ClothingPassport {
    string public constant name = "Clothing Passport";
    string public constant symbol = "CPASS";

    struct Passport {
        bytes32 photoHash;   // keccak256/sha256 of the listing photo set
        string metadataURI;  // ipfs:// CID with photos, size, condition, history
        uint64 mintedAt;
    }

    uint256 public nextTokenId = 1;

    mapping(uint256 => address) private _ownerOf;
    mapping(address => uint256) private _balanceOf;
    mapping(uint256 => address) private _approved;
    mapping(uint256 => Passport) private _passports;

    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);
    event PassportMinted(uint256 indexed tokenId, address indexed seller, bytes32 photoHash, string metadataURI);

    /// @notice Mint a passport for a garment being listed.
    /// @param photoHash Hash of the listing photo set (computed off-chain).
    /// @param metadataURI IPFS URI (ipfs://<CID>) with item metadata.
    /// @return tokenId The new passport token id (also used as listingId).
    function mintPassport(bytes32 photoHash, string calldata metadataURI)
        external
        returns (uint256 tokenId)
    {
        require(photoHash != bytes32(0), "photoHash required");
        require(bytes(metadataURI).length > 0, "metadataURI required");
        tokenId = nextTokenId++;
        _ownerOf[tokenId] = msg.sender;
        _balanceOf[msg.sender] += 1;
        _passports[tokenId] = Passport({
            photoHash: photoHash,
            metadataURI: metadataURI,
            mintedAt: uint64(block.timestamp)
        });
        emit Transfer(address(0), msg.sender, tokenId);
        emit PassportMinted(tokenId, msg.sender, photoHash, metadataURI);
    }

    function ownerOf(uint256 tokenId) external view returns (address) {
        address owner = _ownerOf[tokenId];
        require(owner != address(0), "token does not exist");
        return owner;
    }

    function balanceOf(address owner) external view returns (uint256) {
        require(owner != address(0), "zero address");
        return _balanceOf[owner];
    }

    function tokenURI(uint256 tokenId) external view returns (string memory) {
        require(_ownerOf[tokenId] != address(0), "token does not exist");
        return _passports[tokenId].metadataURI;
    }

    function photoHashOf(uint256 tokenId) external view returns (bytes32) {
        require(_ownerOf[tokenId] != address(0), "token does not exist");
        return _passports[tokenId].photoHash;
    }

    function passportOf(uint256 tokenId)
        external
        view
        returns (bytes32 photoHash, string memory metadataURI, uint64 mintedAt)
    {
        require(_ownerOf[tokenId] != address(0), "token does not exist");
        Passport storage p = _passports[tokenId];
        return (p.photoHash, p.metadataURI, p.mintedAt);
    }

    function approve(address to, uint256 tokenId) external {
        address owner = _ownerOf[tokenId];
        require(owner != address(0), "token does not exist");
        require(msg.sender == owner, "not owner");
        _approved[tokenId] = to;
        emit Approval(owner, to, tokenId);
    }

    function getApproved(uint256 tokenId) external view returns (address) {
        require(_ownerOf[tokenId] != address(0), "token does not exist");
        return _approved[tokenId];
    }

    /// @notice Transfer the passport, e.g. seller -> buyer after escrow release.
    function transferFrom(address from, address to, uint256 tokenId) external {
        address owner = _ownerOf[tokenId];
        require(owner != address(0), "token does not exist");
        require(from == owner, "from is not owner");
        require(to != address(0), "zero address");
        require(msg.sender == owner || msg.sender == _approved[tokenId], "not authorized");
        _approved[tokenId] = address(0);
        _ownerOf[tokenId] = to;
        _balanceOf[from] -= 1;
        _balanceOf[to] += 1;
        emit Transfer(from, to, tokenId);
    }

    /// @notice ERC-165 style interface check (ERC721 = 0x80ac58cd, ERC165 = 0x01ffc9a7).
    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == 0x80ac58cd || interfaceId == 0x01ffc9a7;
    }
}
