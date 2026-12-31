# DAG-augmented HotStuff with FairDAG-RL ordering

> **Implementation status:** This document describes the intended design, not a
> guarantee that every item below is implemented. The experimental adapter is
> enabled by default; set `FAIRDAG_DAG_AUGMENTED=0` on each replica to disable it.
> The current proposal path constructs vertices from collected order rows and
> passes a supporter count to the adapter; it does not verify independently
> signed availability certificates. Ordering still uses the collected rows.
> This is a HotStuff-based prototype, not a native FairDAG DAG consensus.


This document freezes the experimental architecture for the prototype requested
for the FairDAG comparison. It is a carrier adapter, not a native
FairDAG/Tusk implementation: HotStuff remains the final QC/commit protocol.

## Scope and claim boundary

The prototype reproduces the FairDAG paper's relevant separation:

1. a multi-proposer causal DAG layer disseminates replica-local orderings;
2. a committed DAG cut/sub-DAG supplies the local-order evidence; and
3. the FairDAG-RL ordering layer constructs a dependency graph, SCC batches,
   and a deterministic final order.

The prototype does not claim the safety, liveness, commit latency, or
throughput properties of a native Tusk/DAG-Rider/Bullshark carrier. The
experimental name is `DAG-augmented FairDAG-HS`.

## Architecture

```text
replica-local receive order
        |
        v
multi-proposer DAG vertex (round, proposer, local-order slice, parents)
        |
        v
strong/weak parent validation and availability tracking
        |
        v
deterministic committed DAG cut selected by the HotStuff proposal/QC path
        |
        v
FairDAG-RL: committed local-order rows -> weighted dependency graph
        |
        v
SCC condensation -> topological batches -> deterministic intra-batch order
        |
        v
HotStuff block commands / execution
```

## DAG vertex contract

For round `r`, every participating replica may produce at most one vertex
`v(proposer,r)`. A vertex carries:

- `epoch` and `round`;
- `proposer_id`;
- a deterministic local-order slice of transaction digests;
- at least `n-f` parent references from round `r-1` (strong edges);
- up to `f` optional earlier parent references (weak edges);
- a digest over all fields and the proposer signature.

The implementation must preserve the proposer self-chain
`v(proposer,r-1) -> v(proposer,r)` whenever `r > 0`. A vertex is eligible for
the committed cut only after its parent closure is available and its
availability certificate has reached the configured threshold.

## HotStuff adapter

HotStuff remains responsible for proposal, vote, QC, lock, and final commit.
The proposal payload carries a canonical `DagCut` manifest consisting of
sorted committed vertex digests and the cut digest. All replicas reconstruct
the same cut from the manifest before invoking FairDAG-RL. The DAG layer never
changes HotStuff quorum or lock rules.

## FairDAG-RL input boundary

Only local-order slices from the committed cut are passed to the existing
upstream-semantics ordering core. The ordering core must not consume a local
uncommitted DAG view for final output. Its output is identified by an order
digest and is deterministic for the tuple:

```text
(epoch, cut_digest, committed_vertex_set, local-order rows, n, f, gamma)
```

## Validation gates

- **DAG structure:** at least two proposers create vertices in the same round;
  parent references, strong/weak edges, and self-chain checks pass.
- **Cut agreement:** every replica derives the same sorted vertex set and cut
  digest from the HotStuff-committed manifest.
- **Ordering differential:** the FairDAG-RL output matches the existing
  upstream ordering oracle on the same committed local-order rows.
- **Replay:** all replicas produce the same final-order digest for the same
  committed cut.
- **Failure classification:** missing parents, duplicate vertices,
  equivocation, and incomplete cuts are rejected or deferred and are not
  silently converted into empty fairness evidence.

## Non-goals for this revision

- no claim of native FairDAG/Tusk consensus;
- no direct TPS/latency ranking against native FairDAG;
- no FlashOrder-DAG integration in this prototype;
- no change to the paper's existing HotStuff FlashOrder benchmark.

## Current implementation status

The structural adapter is enabled by default in the FairDAG-RL process.
Set `FAIRDAG_DAG_AUGMENTED=0` on every replica to disable it, or set it to
`1` to explicitly enable it. In that mode, the existing leader-side
collection of replica local-order messages is represented as a deterministic
multi-proposer vertex cut, validated by the adapter, and encoded in the
HotStuff block `extra` manifest. Every receiving HotStuff process validates the
manifest header, canonical vertex ordering, and cut digest before accepting the
block.

The current repository version does not yet provide independent DAG vertex
wire dissemination or a native DAG commit protocol. It is therefore an
instrumented DAG-augmented HotStuff adapter, not a native FairDAG/Tusk
reproduction. The structural contract is tested by
`test_dag_augmented_fairdag_hs`.
