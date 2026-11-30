/*
 * Soundness of the FHE-operation model of fv/specs/ERC7984ERC20Wrapper/setup/fhe.spec against the FHEVM host executor
 * (node_modules/@fhevm/host-contracts-cleartext/src/contracts/FHEVMExecutor.sol, version 0.13.0-1).
 *
 * The wrapper's specs summarize `Impl.add`, `sub`, `ge`, `le`, `eq`, `ne`, `min`, `max`, `select`, `trivialEncrypt`
 * and `verify`. Each summary gives the caller a transient permission on the result and never reverts (F4). These
 * rules check on the real executor, for the operations the wrapper uses, that
 *  - the result is transiently allowed to the caller;
 *  - the operation reverts when the caller may not use an operand, which the model drops;
 *  - with operands the caller may use, of the right type, the only other reverts are a paused ACL, the HCU limit and
 *    block 0. So ASSUMPTIONS.md A11 lists every revert the model drops for these operations.
 * The plaintext values (F1) are computed off-chain and are not covered here.
 *
 * The executor calls the ACL, the HCU limit and the input verifier at constant addresses outside the scene. The ACL
 * is the ghost model of fhe.spec, with the revert condition that acl.spec proves for a call from the executor
 * (allowTransientRevertsExactlyWhen: only while paused). The HCU limit and the input verifier may refuse, by ghosts.
 */

methods {
    function typeOfHandle(bytes32) external returns (uint8) envfree;
    function asUint(bytes32) external returns (uint256) envfree;

    function _.isAllowed(bytes32 h, address a) external => cvlIsAllowed(h, a) expect bool;
    function _.allowTransient(bytes32 h, address a) external => cvlAllowTransientByExecutor(h, a) expect void;

    function _.checkHCUForFheAdd(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheSub(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheGe(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheLe(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheEq(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheNe(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheMin(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForFheMax(FHEVMExecutorHarness.FheType t, bytes1 s, bytes32 l, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForIfThenElse(FHEVMExecutorHarness.FheType t, bytes32 l, bytes32 m, bytes32 r, bytes32 res, address c) external => cvlHcu() expect void;
    function _.checkHCUForTrivialEncrypt(FHEVMExecutorHarness.FheType t, bytes32 res, address c) external => cvlHcu() expect void;

    function _.verifyInput(FHEVMExecutor.ContextUserInputs ctx, bytes32 h, bytes proof) external => cvlInputVerifier(h) expect bytes32;
}

/* ------------------------------------------------------------------ the ACL model of fhe.spec */

ghost mapping(bytes32 => mapping(address => bool)) aclPersist;
ghost mapping(bytes32 => mapping(address => bool)) aclTransient;
ghost bool aclPaused;

function cvlIsAllowed(bytes32 h, address a) returns bool {
    return aclPersist[h][a] || aclTransient[h][a];
}

/// ACL.allowTransient called by the executor: reverts only while the ACL is paused (acl.spec,
/// allowTransientRevertsExactlyWhen), otherwise grants the transient permission (allowTransientGrantsOnlyThatTransientPermission).
function cvlAllowTransientByExecutor(bytes32 h, address a) {
    if (aclPaused) {
        revert("the ACL is paused");
    }
    aclTransient[h][a] = true;
}

/* ------------------------------------------------------------------ the HCU limit and the input verifier */

ghost bool hcuRefuses;
ghost bool inputVerifierRefuses;
ghost inputVerifierResult(bytes32) returns bytes32;

function cvlHcu() {
    if (hcuRefuses) {
        revert("HCU limit exceeded");
    }
}

function cvlInputVerifier(bytes32 h) returns bytes32 {
    if (inputVerifierRefuses) {
        revert("the input proof is rejected");
    }
    return inputVerifierResult(h);
}

/* ------------------------------------------------------------------ the operations the wrapper uses */

definition TYPE_BOOL() returns uint8 = 0;
definition TYPE_UINT64() returns uint8 = 5;

/// The binary operations: 0 add, 1 sub, 2 ge, 3 le, 4 eq, 5 ne, 6 min, 7 max.
function binaryOp(env e, uint8 op, bytes32 l, bytes32 r, bytes1 s) returns bytes32 {
    require op <= 7, "the eight binary operations that fhe.spec summarizes";
    if (op == 0) { return fheAdd(e, l, r, s); }
    if (op == 1) { return fheSub(e, l, r, s); }
    if (op == 2) { return fheGe(e, l, r, s); }
    if (op == 3) { return fheLe(e, l, r, s); }
    if (op == 4) { return fheEq(e, l, r, s); }
    if (op == 5) { return fheNe(e, l, r, s); }
    if (op == 6) { return fheMin(e, l, r, s); }
    return fheMax(e, l, r, s);
}

function binaryOpReverts(env e, uint8 op, bytes32 l, bytes32 r, bytes1 s) returns bool {
    require op <= 7, "the eight binary operations that fhe.spec summarizes";
    if (op == 0) { fheAdd@withrevert(e, l, r, s); }
    else if (op == 1) { fheSub@withrevert(e, l, r, s); }
    else if (op == 2) { fheGe@withrevert(e, l, r, s); }
    else if (op == 3) { fheLe@withrevert(e, l, r, s); }
    else if (op == 4) { fheEq@withrevert(e, l, r, s); }
    else if (op == 5) { fheNe@withrevert(e, l, r, s); }
    else if (op == 6) { fheMin@withrevert(e, l, r, s); }
    else { fheMax@withrevert(e, l, r, s); }
    return lastReverted;
}

/// The result of a binary operation is transiently allowed to its caller (`cvlFheBin`).
rule binaryResultIsTransientlyAllowedToCaller(env e, uint8 op, bytes32 l, bytes32 r, bytes1 s) {
    bytes32 res = binaryOp(e, op, l, r, s);
    assert aclTransient[res][e.msg.sender];
}

/// The result of `select` is transiently allowed to its caller (`cvlFheSelect`).
rule selectResultIsTransientlyAllowedToCaller(env e, bytes32 c, bytes32 a, bytes32 b) {
    bytes32 res = fheIfThenElse(e, c, a, b);
    assert aclTransient[res][e.msg.sender];
}

/// The result of a trivial encryption is transiently allowed to its caller (`cvlTrivial`).
rule trivialEncryptResultIsTransientlyAllowedToCaller(env e, uint256 v, FHEVMExecutorHarness.FheType t) {
    bytes32 res = trivialEncrypt(e, v, t);
    assert aclTransient[res][e.msg.sender];
}

/// A verified input is transiently allowed to the calling contract (`cvlVerify`; `Impl.verify` then allows the user).
rule verifiedInputIsTransientlyAllowedToCaller(env e, bytes32 h, address user, bytes proof, FHEVMExecutorHarness.FheType t) {
    bytes32 res = verifyInput(e, h, user, proof, t);
    assert aclTransient[res][e.msg.sender];
}

/// A binary operation reverts when the caller may not use an operand handle. The model (`cvlFheBin`) does not.
rule binaryOpRevertsWhenCallerMayNotUseAnOperand(env e, uint8 op, bytes32 l, bytes32 r, bytes1 s) {
    require !cvlIsAllowed(l, e.msg.sender) || (s == to_bytes1(0) && !cvlIsAllowed(r, e.msg.sender)),
        "the property: the caller may not use the left operand, or the right one when it is a handle";
    assert binaryOpReverts(e, op, l, r, s);
}

/// `select` reverts when the caller may not use an operand handle. The model (`cvlFheSelect`) does not.
rule selectRevertsWhenCallerMayNotUseAnOperand(env e, bytes32 c, bytes32 a, bytes32 b) {
    require !cvlIsAllowed(c, e.msg.sender) || !cvlIsAllowed(a, e.msg.sender) || !cvlIsAllowed(b, e.msg.sender),
        "the property: the caller may not use one of the operands";
    fheIfThenElse@withrevert(e, c, a, b);
    assert lastReverted;
}

/// With euint64 operands the caller may use, a binary operation reverts only while the ACL is paused, when the HCU
/// limit refuses, or in block 0. These are the reverts ASSUMPTIONS.md A11 lists for operations on usable operands.
rule binaryOpRevertsOnlyForListedReasons(env e, uint8 op, bytes32 l, bytes32 r, bytes1 s) {
    require e.msg.value == 0, "the executor's operations are non-payable and the rule asserts that the call does not revert";
    require s == to_bytes1(0) || s == to_bytes1(1), "the property: a scalar flag, as Impl passes it";
    require typeOfHandle(l) == TYPE_UINT64(), "the property: euint64 operands, the type the wrapper computes on";
    require cvlIsAllowed(l, e.msg.sender), "the property: the caller may use the left operand";
    require s == to_bytes1(1)
        ? to_mathint(asUint(r)) <= max_uint64
        : (cvlIsAllowed(r, e.msg.sender) && typeOfHandle(r) == TYPE_UINT64()),
        "the property: a scalar right operand fits 64 bits, a handle is a usable euint64";

    bool reverted = binaryOpReverts(e, op, l, r, s);

    assert reverted <=> (aclPaused || hcuRefuses || e.block.number == 0);
}

/// With a usable ebool condition and usable branches of one supported type, `select` reverts only while the ACL is
/// paused, when the HCU limit refuses, or in block 0.
rule selectRevertsOnlyForListedReasons(env e, bytes32 c, bytes32 a, bytes32 b) {
    require e.msg.value == 0, "the executor's operations are non-payable and the rule asserts that the call does not revert";
    require typeOfHandle(c) == TYPE_BOOL(), "the property: an ebool condition";
    require typeOfHandle(a) == TYPE_UINT64() && typeOfHandle(b) == TYPE_UINT64(), "the property: euint64 branches, the type the wrapper selects";
    require cvlIsAllowed(c, e.msg.sender) && cvlIsAllowed(a, e.msg.sender) && cvlIsAllowed(b, e.msg.sender),
        "the property: the caller may use every operand";

    fheIfThenElse@withrevert(e, c, a, b);

    assert lastReverted <=> (aclPaused || hcuRefuses || e.block.number == 0);
}

/// A trivial encryption of a value that fits its type (ebool or euint64) reverts only while the ACL is paused, when
/// the HCU limit refuses, or in block 0.
rule trivialEncryptRevertsOnlyForListedReasons(env e, uint256 v, FHEVMExecutorHarness.FheType t) {
    require e.msg.value == 0, "trivialEncrypt is non-payable and the rule asserts that the call does not revert";
    require (t == FHEVMExecutorHarness.FheType.Bool && v <= 1) || (t == FHEVMExecutorHarness.FheType.Uint64 && v <= max_uint64),
        "the property: an ebool or euint64 value in range, the types the wrapper encrypts";

    trivialEncrypt@withrevert(e, v, t);

    assert lastReverted <=> (aclPaused || hcuRefuses || e.block.number == 0);
}
