# TODOS

## Round 2

### Key and secret capture, returned to the agent
**What:** `guide_step.capture` (secret/text/path/bool from clipboard or nearby text), with a masked confirm card.
**Why:** It's the "never paste a key" edge; the design names it as the core differentiator.
**Pros:** The agent writes `.env` itself, and the user never pastes anything.
**Cons:** It's the riskiest privacy code: redaction exemptions, memory-only storage, re-delivery on a lost response.
**Context:** Fully specified in docs/designs/over-the-shoulder.md under "Privacy, secrets and self-exclusion" and "Clipboard". v1 rejects `capture` with `not_in_v1`. Deferred by D2 in the CEO review.
**Effort estimate:** human M / CC S
**Priority:** P1
**Depends on / blocked by:** v1 T6, T7

### Private-apps settings screen
**What:** A UI to add bundle IDs (banks etc.) to the never-capture list.
**Why:** Users have private apps beyond the built-in list.
**Pros:** Full privacy control.
**Cons:** It adds a settings window.
**Context:** v1 ships a built-in list (password managers, Messages, Mail, Keychain). Deferred by D4.
**Effort estimate:** human S / CC S
**Priority:** P2
**Depends on / blocked by:** v1 T7

### First-run permissions tour
**What:** On first launch the app points at its own Screen Recording and Accessibility toggles.
**Why:** It dogfoods the product and makes onboarding smooth.
**Pros:** A great demo-video moment.
**Cons:** An extra flow to build.
**Context:** Deferred by D5 (delegated to the easiest option).
**Effort estimate:** human S / CC S
**Priority:** P2
**Depends on / blocked by:** v1 T5, T6

### Notarized release pipeline
**What:** GitHub Actions builds, signs, notarizes and attaches a .dmg on tag.
**Why:** Distribution to other people.
**Pros:** A one-click install for users.
**Cons:** It needs the $99 Apple Developer account.
**Context:** v1 installs from source with a local identity. Deferred under D5's delegation.
**Effort estimate:** human M / CC S
**Priority:** P2
**Depends on / blocked by:** an Apple Developer account

### Codex and Cursor setup and testing
**What:** Verified setup lines and a run of the install guide from Codex and Cursor.
**Why:** "Works with any AI" (success criterion 5).
**Pros:** It proves the agent-agnostic claim.
**Cons:** Both need installing first.
**Context:** Neither is installed on the dev Mac. Deferred under D5's delegation.
**Effort estimate:** human S / CC S
**Priority:** P2
**Depends on / blocked by:** installing Codex/Cursor

### Voice and replayable trails
**What:** On-device speech in and out; saving completed guides as replayable "trails".
**Why:** The tutor feel, and reuse without a model call.
**Pros:** Big "whoa" factor.
**Cons:** Large scope.
**Context:** Listed as "later" in the design doc and in the second opinion.
**Effort estimate:** human L / CC M
**Priority:** P3
**Depends on / blocked by:** v1 complete
