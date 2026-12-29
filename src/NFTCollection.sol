// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC721Burnable} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721Burnable.sol";
import {ERC721URIStorage} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title NFTCollection - 支持铸造、元数据管理的 ERC721 合约
contract NFTCollection is ERC721, ERC721Burnable, ERC721URIStorage, Ownable {
    uint256 private _nextTokenId;
    uint256 public constant MAX_SUPPLY = 10_000;

    error NFTCollection_ExceedsMaxSupply();

    event NFTMinted(address indexed to, uint256 indexed tokenId, string tokenURI);

    constructor(
        string memory name_,
        string memory symbol_
    ) ERC721(name_, symbol_) Ownable(msg.sender) {}

    /// @notice 管理员铸造 NFT
    function safeMint(address to, string memory uri) public onlyOwner returns (uint256) {
        if (_nextTokenId >= MAX_SUPPLY) revert NFTCollection_ExceedsMaxSupply();
        uint256 tokenId = _nextTokenId++;
        _safeMint(to, tokenId);
        _setTokenURI(tokenId, uri);
        emit NFTMinted(to, tokenId, uri);
        return tokenId;
    }

    /// @notice 批量铸造
    function safeMintBatch(address to, string[] memory uris) public onlyOwner returns (uint256[] memory) {
        uint256 length = uris.length;
        if (_nextTokenId + length > MAX_SUPPLY) revert NFTCollection_ExceedsMaxSupply();
        uint256[] memory ids = new uint256[](length);
        for (uint256 i = 0; i < length;) {
            uint256 tokenId = _nextTokenId++;
            _safeMint(to, tokenId);
            _setTokenURI(tokenId, uris[i]);
            ids[i] = tokenId;
            emit NFTMinted(to, tokenId, uris[i]);
            unchecked { ++i; }
        }
        return ids;
    }

    function totalSupply() public view returns (uint256) {
        return _nextTokenId;
    }

    // --- 以下为 ERC721URIStorage 与 ERC721 的冲突函数覆盖 ---

    function tokenURI(uint256 tokenId)
        public
        view
        override(ERC721, ERC721URIStorage)
        returns (string memory)
    {
        return super.tokenURI(tokenId);
    }

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721, ERC721URIStorage)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}