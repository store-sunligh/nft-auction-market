// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {NFTCollection} from "../src/NFTCollection.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract NFTCollectionTest is Test {
    NFTCollection public nft;
    address public owner = address(this);
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");

    function setUp() public {
        nft = new NFTCollection("TestNFT", "TNFT");
    }

    function test_mintSuccess() public {
        vm.prank(owner);
        uint256 id = nft.safeMint(alice, "ipfs://test");
        assertEq(id, 0);
        assertEq(nft.ownerOf(0), alice);
        assertEq(nft.tokenURI(0), "ipfs://test");
    }

    function test_mintRevertNonOwner() public {
        vm.prank(alice);
        vm.expectRevert();
        nft.safeMint(alice, "ipfs://test");
    }

    function test_mintBatch() public {
        string[] memory uris = new string[](3);
        uris[0] = "ipfs://a";
        uris[1] = "ipfs://b";
        uris[2] = "ipfs://c";

        vm.prank(owner);
        uint256[] memory ids = nft.safeMintBatch(bob, uris);
        assertEq(ids.length, 3);
        assertEq(ids[0], 0);
        assertEq(ids[2], 2);
        assertEq(nft.totalSupply(), 3);
    }

    function test_transfer() public {
        vm.prank(owner);
        nft.safeMint(alice, "ipfs://test");
        vm.prank(alice);
        nft.transferFrom(alice, bob, 0);
        assertEq(nft.ownerOf(0), bob);
    }

    function test_burn() public {
        vm.prank(owner);
        nft.safeMint(alice, "ipfs://test");
        vm.prank(alice);
        nft.burn(0);
        vm.expectRevert();
        nft.ownerOf(0);
    }
}