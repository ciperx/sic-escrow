// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SICEscrowV04} from "../contracts/SICEscrowV04.sol";

/// @notice Runs the v0.4 testnet flows against an already deployed Base Sepolia escrow.
/// @dev Testnet only. Env: PRIVATE_KEY (poster/owner/arbiter), WORKER_KEY, ESCROW.
///      Covers: direct hire (claimTask -> submitResult -> accept -> claim), bounty
///      (submitProposal twice -> selectSubmission -> accept -> claim), dispute ->
///      resolveDispute(0) -> claim, cancel -> claim, claimFor with an EIP-712 signature,
///      and opens a short-deadline task for refundTask (run script/RefundFlowV04.s.sol after it expires).
contract FullFlowV04 is Script {
    uint256 internal constant AMOUNT = 50_000; // 0.05 USDC
    uint64 internal constant WINDOW = 3600;

    function run() external {
        uint256 posterKey = vm.envUint("PRIVATE_KEY");
        uint256 workerKey = vm.envUint("WORKER_KEY");
        address poster = vm.addr(posterKey);
        address worker = vm.addr(workerKey);
        SICEscrowV04 escrow = SICEscrowV04(payable(vm.envAddress("ESCROW")));
        IERC20 usdc = IERC20(address(escrow.usdc()));
        require(block.chainid == 84532, "Base Sepolia only");

        console2.log("escrow", address(escrow));
        console2.log("poster", poster);
        console2.log("worker", worker);

        // ---------- A: direct hire, open claimTask path ----------
        vm.startBroadcast(posterKey);
        usdc.approve(address(escrow), 500_000); // 0.5 USDC for the whole run
        uint256 a = escrow.postTask(AMOUNT, uint64(block.timestamp + WINDOW), keccak256("a"), address(0));
        vm.stopBroadcast();
        vm.startBroadcast(workerKey);
        escrow.claimTask(a);
        escrow.submitResult(a, keccak256("a-result"));
        vm.stopBroadcast();
        vm.startBroadcast(posterKey);
        escrow.acceptTask(a);
        escrow.claim(poster, escrow.claimable(poster)); // owner fee share
        vm.stopBroadcast();
        vm.startBroadcast(workerKey);
        escrow.claim(worker, escrow.claimable(worker));
        vm.stopBroadcast();
        console2.log("A direct hire task", a, "status", uint256(escrow.getTask(a).status));

        // ---------- B: bounty with two proposals ----------
        vm.startBroadcast(posterKey);
        uint256 b = escrow.postBounty(AMOUNT, uint64(block.timestamp + WINDOW), keccak256("b"), address(0));
        vm.stopBroadcast();
        vm.startBroadcast(workerKey);
        escrow.submitProposal(b, keccak256("b-proposal-1"));
        escrow.submitProposal(b, keccak256("b-proposal-2"));
        vm.stopBroadcast();
        vm.startBroadcast(posterKey);
        escrow.selectSubmission(b, worker, keccak256("b-proposal-2"));
        escrow.acceptTask(b);
        vm.stopBroadcast();
        vm.startBroadcast(workerKey);
        escrow.claim(worker, escrow.claimable(worker));
        vm.stopBroadcast();
        console2.log("B bounty task", b, "status", uint256(escrow.getTask(b).status));
        console2.log("B bounty flag", escrow.getTask(b).bounty, "worker", escrow.getTask(b).worker);

        // ---------- C: dispute, arbiter refunds the poster ----------
        vm.startBroadcast(posterKey);
        uint256 c = escrow.postTask(AMOUNT, uint64(block.timestamp + WINDOW), keccak256("c"), address(0));
        vm.stopBroadcast();
        vm.startBroadcast(workerKey);
        escrow.claimTask(c);
        escrow.submitResult(c, keccak256("c-result"));
        vm.stopBroadcast();
        vm.startBroadcast(posterKey);
        escrow.disputeTask(c, keccak256("c-reason"));
        escrow.resolveDispute(c, 0);
        uint256 posterCredit = escrow.claimable(poster);
        escrow.claim(poster, posterCredit);
        vm.stopBroadcast();
        console2.log("C dispute task", c, "status", uint256(escrow.getTask(c).status));
        console2.log("C refund claimed", posterCredit);

        // ---------- D: cancel an open task ----------
        vm.startBroadcast(posterKey);
        uint256 d = escrow.postTask(AMOUNT, uint64(block.timestamp + WINDOW), keccak256("d"), address(0));
        escrow.cancelTask(d);
        escrow.claim(poster, escrow.claimable(poster));
        vm.stopBroadcast();
        console2.log("D cancel task", d, "status", uint256(escrow.getTask(d).status));

        // ---------- E: claimFor with an EIP-712 signature from the worker ----------
        vm.startBroadcast(posterKey);
        uint256 e = escrow.postTask(AMOUNT, uint64(block.timestamp + WINDOW), keccak256("e"), address(0));
        vm.stopBroadcast();
        vm.startBroadcast(workerKey);
        escrow.claimTask(e);
        escrow.submitResult(e, keccak256("e-result"));
        vm.stopBroadcast();
        vm.startBroadcast(posterKey);
        escrow.acceptTask(e);
        vm.stopBroadcast();
        uint256 eCredit = escrow.claimable(worker);
        uint64 expiry = uint64(block.timestamp + 3600);
        bytes32 digest = escrow.claimDigest(worker, worker, eCredit, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(workerKey, digest);
        bytes memory sig = abi.encodePacked(r, s, v);
        vm.startBroadcast(posterKey); // relayer pays gas; creditor is the worker
        escrow.claimFor(worker, worker, eCredit, expiry, sig);
        vm.stopBroadcast();
        console2.log("E claimFor task", e, "credited", eCredit);
        console2.log("E worker nonce", escrow.claimNonce(worker));

        // ---------- F: open a short-deadline task for refundTask ----------
        vm.startBroadcast(posterKey);
        uint256 f = escrow.postTask(AMOUNT, uint64(block.timestamp + 45), keccak256("f"), address(0));
        vm.stopBroadcast();
        console2.log("F refund-pending task", f, "deadline", escrow.getTask(f).deadline);

        console2.log("poster usdc", usdc.balanceOf(poster), "worker usdc", usdc.balanceOf(worker));
        console2.log("claimableTotal", escrow.claimableTotal(), "totalEscrowed", escrow.totalEscrowed());
    }
}
