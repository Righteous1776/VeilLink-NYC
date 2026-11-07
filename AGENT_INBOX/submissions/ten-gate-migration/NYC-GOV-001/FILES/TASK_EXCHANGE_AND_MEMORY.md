# Task, dual inbox and memory operations — proposed
TASK-ID remains stable across sessions. SESSION_STATE.json records session ID, base_main_sha, observed_branch_sha, branch, read/write/protected sets, current lease/Owner authorization, inflight_mutations, validation receipts, one next_atomic_action. HANDOFF.md points to exact files/PR/CI and unresolved risks. Any UNCERTAIN mutation is read back before retry.

AGENT_EXCHANGE is the B message bus only. Messages are immutable JSON; receipts are separate immutable objects. Only trusted Relay/Governor delivers messages and receipt writes. RECEIVED/READ/RESPONDED require actual evidence; a reply binds to the original ID. Lane may write MESSAGE_DRAFT, not claim delivery. Scan P0/P1 on start/resume/pre-write/pre-complete.

AGENT_INBOX is the C six-file proposal gate. Independent lifecycle: DROPPED -> TRIAGED -> ACCEPTED/DEFERRED/REJECTED -> BATCHED -> APPLIED -> VERIFIED -> ARCHIVED. No Agent self-accepts or applies. A PR merging an Inbox proposal never automatically changes app source.

V1.5 memory private local DB: M00 governance summaries, M01 <=50 active Owner instructions, M02 tasks, M03 decisions, M04 evidence, M05 incidents, M06 sessions, M07 sleep candidates, M08 archive, M09 forgetting ledger. Never include keys or personal confidential data in shared Git. M07 promoted only after Owner/Governor review; no background schedule created.
