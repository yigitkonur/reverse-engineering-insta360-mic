# method, evidence, and confidence

**evidence:** physically confirmed, statically confirmed, derived, inferred, unverified

**scope:** stock insta360 mic pro behavior; no firmware replacement

**last checked:** 2026-07-19

this project keeps five evidence grades separate because a parser passing its own tests is not the same thing as a microphone accepting a request.

## the grades

**section evidence:** derived

- **physically confirmed** means stock hardware produced the observation and a strict decoder accepted it. the session must also record which operations did *not* happen.
- **statically confirmed** means two independently inspected official artifacts, or one artifact plus a strong structural cross-check, support the claim.
- **derived** means a deterministic calculation from confirmed bytes: a length, checksum, hash, offset, pixel count, or packing rule.
- **inferred** is the best explanation of the evidence but still lacks direct observation.
- **unverified** covers recovered or implemented behavior that has not completed on physical hardware.

## source order

**section evidence:** derived

source authority is ranked like this:

1. a strict physical capture from stock hardware;
2. official firmware and official app behavior that independently agree;
3. one official binary or package with structural validation;
4. official user documentation;
5. an inference that explains the sources above.

community reports can point toward a question, but they do not promote a claim in this repository.

## reproducibility rules

**section evidence:** derived

all published examples use synthetic identities and synthetic packet fixtures. vendor packages are obtained separately from official sources, hashed locally, and never committed. physical claims include the request count, response validation, retry count, rollback count, and whether any firmware-adjacent path existed.

the public Python package is deliberately offline. its tests prove that local parsing, conversion, and validation behave as documented. they do not claim that a device operation succeeded.
