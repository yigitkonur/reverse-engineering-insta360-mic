# guarded whole-group writes

**evidence:** physically confirmed, statically confirmed, derived

**scope:** safety model and one completed vibration mutation

**last checked:** 2026-07-19

## why the whole group matters

**section evidence:** statically confirmed

the stock app mutates its cached Common or More object and transmits the complete group. a safe implementation must therefore read the latest group, change exactly one expected offset, and preserve every peer byte. sending a narrow field record is not established behavior.

## minimum transaction

**section evidence:** derived

1. bind the operation to one canonical transmitter identity;
2. observe stock authorization without granting it;
3. read one fresh complete group and validate every byte;
4. obtain explicit approval for the exact before/after value;
5. immediately repeat the read as a commit guard;
6. issue at most one whole-group SET with no automatic retry;
7. require the exact message ID, success status, and expected empty body;
8. read the whole group again and compare every proposed byte.

an ambiguous acknowledgement is followed by GET, never a blind retry. rollback is a second mutation and needs separate approval plus its own fresh guards.

## physical result

**section evidence:** physically confirmed

one guarded transaction changed More offset 9 from vibration On to Off. all eleven peer bytes matched preflight, the device returned a strict success acknowledgement, and postflight matched the full proposed vector. there was one SET invocation, zero retries, zero rollback, and zero firmware operation.

no other field is claimed as physically written.
