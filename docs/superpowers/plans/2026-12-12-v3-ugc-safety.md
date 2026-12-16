# V3 UGC safety remediation

Apple rejected 1.0.17 (2026121202), submission
de96b45e-26a6-4956-834f-716967735723, under guideline 1.2. The legacy
client has safety screens, but the V3 entry point bypasses them.

## Constitution Review

Reviewed the engineering constitution and its current compliance review.
Public reading remains available without authentication or NFC. Terms gate
account entry and participation. Blocking is an explicit, reversible,
account-scoped local filter; it does not change another user's qualifications
or globally suppress content. Reports are explicitly shared with the operator,
authenticated using the existing hosted session, reason coded, and stored in
the private safety intake queue. The server resolves the content author;
clients cannot impersonate reporters or invent a reported author. Pending
reports and block preferences must survive restart without introducing a
business-content replica or exposing private credentials. Operator logs must
not contain notes, tokens, or user identifiers.

## Implementation

1. Present zero-tolerance terms before V3 registration/login and require
   acceptance for participation by existing sessions.
2. Add report and block/report actions to shared V3 cards, including replies.
3. Persist account/Core-scoped blocks and report outbox in secure storage;
   hide blocked authors immediately and provide unblock/retry controls.
4. Add authenticated safety intake with server-resolved public targets,
   bounded inputs, idempotent storage, and an operator notification signal.
5. Verify terms, report delivery, offline blocking/retry, account isolation,
   and all feed/detail surfaces. Document deployment and review evidence.

## Release gates

Backend notification delivery must be configured and verified before claiming
the operator receives reports. Rebuild/upload a new iOS build after tests.
Apple requires a physical-device screen recording of agreement before auth,
reporting, and blocking with immediate removal. Do not resubmit or claim that
recording exists until it has actually been captured and attached/linked in
App Review Information.
