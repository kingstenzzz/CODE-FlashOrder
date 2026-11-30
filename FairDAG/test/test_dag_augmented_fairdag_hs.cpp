#include <cassert>
#include <iostream>
#include <string>
#include <vector>

#include "hotstuff/dag_augmented_fairdag_hs.h"

using dag_augmented_fairdag_hs::DagAugmentedFairDAGHS;
using dag_augmented_fairdag_hs::DagCut;
using dag_augmented_fairdag_hs::DagVertex;

static DagVertex vertex(std::uint64_t id, std::uint32_t round,
                        std::uint16_t proposer,
                        std::vector<std::uint64_t> strong,
                        std::vector<std::uint64_t> weak,
                        std::vector<std::uint64_t> order) {
    DagVertex v;
    v.vertex_id = id;
    v.round = round;
    v.proposer_id = proposer;
    v.strong_parents = std::move(strong);
    v.weak_parents = std::move(weak);
    v.local_order = std::move(order);
    return v;
}

int main() {
    DagAugmentedFairDAGHS adapter(4, 1, 1.0);
    std::string error;
    for (std::uint16_t proposer = 0; proposer < 4; ++proposer) {
        assert(adapter.add_vertex(vertex(100 + proposer, 0, proposer,
                                        {}, {}, {1, 2, 3}), &error));
        assert(adapter.certify_vertex(100 + proposer, 3, &error));
    }

    const std::vector<std::uint64_t> parents{100, 101, 102, 103};
    const std::vector<std::vector<std::uint64_t>> rows{
        {1, 2, 3}, {2, 3, 1}, {3, 1, 2}, {1, 3, 2}};
    for (std::uint16_t proposer = 0; proposer < 4; ++proposer) {
        assert(adapter.add_vertex(vertex(200 + proposer, 1, proposer,
                                        parents, {}, rows[proposer]), &error));
        assert(adapter.certify_vertex(200 + proposer, 3, &error));
    }

    DagCut cut;
    assert(adapter.commit_cut(1, {200, 201, 202, 203}, &cut, &error));
    const auto order = adapter.finalize_fair_order(cut, &error);
    assert(error.empty());
    assert(order.size() == 3);
    assert(adapter.vertex_count() == 8);
    assert(adapter.certified_count() == 8);
    assert(adapter.committed_cut_count() == 1);
    std::cout << "DAG_AUGMENTED_FAIRDAG_HS_OK"
              << " cut_digest=" << cut.digest
              << " order=" << order[0] << "," << order[1] << "," << order[2]
              << " vertices=" << adapter.vertex_count() << "\n";
    return 0;
}
