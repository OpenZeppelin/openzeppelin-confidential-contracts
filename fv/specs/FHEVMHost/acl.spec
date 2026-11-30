/*
 * Soundness of the ACL model of fv/specs/ERC7984ERC20Wrapper/setup/fhe.spec against the FHEVM ACL
 * (node_modules/@fhevm/host-contracts-cleartext/src/contracts/ACL.sol, version 0.13.0-1).
 *
 * The wrapper's specs summarize `Impl.allow`, `allowTransient`, `isAllowed`, `persistAllowed`,
 * `makePubliclyDecryptable` (ACL `allowForDecryption`) and `isPubliclyDecryptable` (ACL `isAllowedForDecryption`)
 * by ghosts that only ever grant and never revert (F4, ASSUMPTIONS.md A11). These rules check on the real ACL that
 *  - `isAllowed` is the transient or the persistent permission, as `cvlIsAllowed` says;
 *  - each grant has the effect the model gives it, and no other effect on permissions;
 *  - each grant reverts exactly when the listed conditions hold: these are the reverts the model drops;
 *  - no entry point removes a persistent permission or a public-decryption flag;
 *  - whether an entry point can remove a transient permission within a transaction, which the model never does.
 *
 * Rules start from an arbitrary ACL state. The executor's address is the constant of
 * fv/harnesses/host/fhevm-config/addresses.sol.
 */

methods {
    function isAllowed(bytes32, address) external returns (bool) envfree;
    function persistAllowed(bytes32, address) external returns (bool) envfree;
    function allowedTransient(bytes32, address) external returns (bool) envfree;
    function isAllowedForDecryption(bytes32) external returns (bool) envfree;
    function isAccountDenied(address) external returns (bool) envfree;
    function paused() external returns (bool) envfree;
    function transientLength() external returns (uint256) envfree;
    function transientKey(bytes32, address) external returns (uint256) envfree;

    // pause() asks the pauser set, a contract outside the scene; no rule here depends on its answer.
    function _.isPauser(address) external => NONDET;

    // getVersion() builds its answer with Strings.toString; no property reads it (cvl-pitfalls W8, W14).
    function Strings.toString(uint256 value) internal returns (string memory) => cvlAnyString();
}

function cvlAnyString() returns string {
    string s;
    return s;
}

definition EXECUTOR() returns address = 0xe3a9105a3a932253A70F126eb1E3b589C643dD24;

/// `allowTransient` appends each key to a list in transient storage: the length in slot 0, the keys in slots 1 to
/// length. A rule starts from arbitrary transient storage, so the Prover can make the next list slot the key slot of
/// another permission (job 60e86e7e: length 10000, keccak256(h2, a2) = 10001). On a chain the list starts empty in
/// every transaction and grows by one per `allowTransient` call, and a keccak256 output below 2^64 has probability
/// 2^-192. ASSUMPTIONS.md H1.
function requireSaneTransientList(bytes32 h, address a) {
    require transientLength() < 2^64,
        "chain fact: transient storage is empty when a transaction starts, and the list grows by one per allowTransient call";
    require transientKey(h, a) >= 2^64, "hash assumption: a keccak256 output below 2^64 has probability 2^-192";
}

/// An upgrade replaces the ACL's code, so no property of this implementation survives it. `multicall` delegatecalls the
/// ACL's own entry points, each of which the parametric rules cover.
definition isOutOfScope(method f) returns bool =
    f.selector == sig:upgradeToAndCall(address, bytes).selector
    || f.selector == sig:multicall(bytes[]).selector;

/// `isAllowed` is the transient or the persistent permission (`cvlIsAllowed`).
rule isAllowedIsTransientOrPersistent(bytes32 h, address a) {
    assert isAllowed(h, a) == (allowedTransient(h, a) || persistAllowed(h, a));
}

/// `allow` grants exactly the persistent permission of `(h, a)` (`cvlAllow`): no other persistent permission, no
/// transient permission and no public-decryption flag changes.
rule allowGrantsOnlyThatPersistentPermission(env e, bytes32 h, address a, bytes32 h2, address a2) {
    bool persistOther = persistAllowed(h2, a2);
    bool transientOther = allowedTransient(h2, a2);
    bool publicOther = isAllowedForDecryption(h2);

    allow(e, h, a);

    assert persistAllowed(h, a), "allow grants the persistent permission";
    assert (h2 != h || a2 != a) => persistAllowed(h2, a2) == persistOther, "no other persistent permission changes";
    assert allowedTransient(h2, a2) == transientOther, "no transient permission changes";
    assert isAllowedForDecryption(h2) == publicOther, "no public-decryption flag changes";
}

/// `allow` reverts exactly when the ACL is paused, the caller is on the deny list, or the caller may not use the handle.
/// The model (`cvlAllow`) never reverts.
rule allowRevertsExactlyWhen(env e, bytes32 h, address a) {
    bool isPaused = paused();
    bool denied = isAccountDenied(e.msg.sender);
    bool callerAllowed = isAllowed(h, e.msg.sender);

    allow@withrevert(e, h, a);

    assert lastReverted <=> (e.msg.value != 0 || isPaused || denied || !callerAllowed);
}

/// `allowTransient` grants exactly the transient permission of `(h, a)` (`cvlAllowTransient`): no other transient
/// permission, no persistent permission and no public-decryption flag changes.
rule allowTransientGrantsOnlyThatTransientPermission(env e, bytes32 h, address a, bytes32 h2, address a2) {
    requireSaneTransientList(h2, a2);
    bool persistOther = persistAllowed(h2, a2);
    bool transientOther = allowedTransient(h2, a2);
    bool publicOther = isAllowedForDecryption(h2);

    allowTransient(e, h, a);

    assert allowedTransient(h, a), "allowTransient grants the transient permission";
    assert (h2 != h || a2 != a) => allowedTransient(h2, a2) == transientOther, "no other transient permission changes";
    assert persistAllowed(h2, a2) == persistOther, "no persistent permission changes";
    assert isAllowedForDecryption(h2) == publicOther, "no public-decryption flag changes";
}

/// `allowTransient` reverts exactly when the ACL is paused, or when a caller other than the executor is on the deny
/// list or may not use the handle. The model (`cvlAllowTransient`) never reverts.
rule allowTransientRevertsExactlyWhen(env e, bytes32 h, address a) {
    bool isPaused = paused();
    bool denied = isAccountDenied(e.msg.sender);
    bool callerAllowed = isAllowed(h, e.msg.sender);

    allowTransient@withrevert(e, h, a);

    assert lastReverted <=> (e.msg.value != 0 || isPaused || (e.msg.sender != EXECUTOR() && (denied || !callerAllowed)));
}

/// `allowForDecryption` of one handle sets exactly that handle's public-decryption flag (`cvlMakePublic`) and changes
/// no permission.
rule allowForDecryptionPublishesOnlyThatHandle(env e, bytes32[] handles, bytes32 h2, address a2) {
    require handles.length == 1, "rule hypothesis: Impl.makePubliclyDecryptable passes a single handle";
    bytes32 h = handles[0];
    bool persistOther = persistAllowed(h2, a2);
    bool transientOther = allowedTransient(h2, a2);
    bool publicOther = isAllowedForDecryption(h2);

    allowForDecryption(e, handles);

    assert isAllowedForDecryption(h), "the handle becomes publicly decryptable";
    assert h2 != h => isAllowedForDecryption(h2) == publicOther, "no other public-decryption flag changes";
    assert persistAllowed(h2, a2) == persistOther, "no persistent permission changes";
    assert allowedTransient(h2, a2) == transientOther, "no transient permission changes";
}

/// `allowForDecryption` of one handle reverts exactly when the ACL is paused, the caller is on the deny list, or the
/// caller may not use the handle. The model (`cvlMakePublic`) never reverts.
rule allowForDecryptionRevertsExactlyWhen(env e, bytes32[] handles) {
    require handles.length == 1, "rule hypothesis: Impl.makePubliclyDecryptable passes a single handle";
    bool isPaused = paused();
    bool denied = isAccountDenied(e.msg.sender);
    bool callerAllowed = isAllowed(handles[0], e.msg.sender);

    allowForDecryption@withrevert(e, handles);

    assert lastReverted <=> (e.msg.value != 0 || isPaused || denied || !callerAllowed);
}

/// No entry point removes a persistent permission or a public-decryption flag. The wrapper's specs rely on this: the
/// model never revokes (callback.spec, receiverHookAmountPreauthorizedForReceiver).
rule persistentPermissionsAndPublicFlagsAreNeverRemoved(env e, method f, bytes32 h, address a)
        filtered { f -> !isOutOfScope(f) } {
    bool persistBefore = persistAllowed(h, a);
    bool publicBefore = isAllowedForDecryption(h);

    calldataarg args;
    f(e, args);

    assert persistBefore => persistAllowed(h, a), "a persistent permission is never removed";
    assert publicBefore => isAllowedForDecryption(h), "a public-decryption flag is never removed";
}

/// The model never removes a transient permission within a transaction. This rule states that for the real ACL.
/// Expected VIOLATED on `cleanTransientStorage`, which anyone may call and which clears every transient permission of
/// the transaction (job 3b14c830). In the wrapper's specs only a contract that the wrapper calls could make that call
/// mid-transaction, the transfer-and-call receiver, which R1 (ASSUMPTIONS.md A12) keeps from changing any state. After
/// such a call the wrapper's next FHE operation on a transient handle reverts (executor.spec), a revert F4 drops.
rule transientPermissionsAreNeverRemoved(env e, method f, bytes32 h, address a)
        filtered { f -> !isOutOfScope(f) } {
    bool transientBefore = allowedTransient(h, a);

    calldataarg args;
    f(e, args);

    assert transientBefore => allowedTransient(h, a), "a transient permission is never removed";
}
