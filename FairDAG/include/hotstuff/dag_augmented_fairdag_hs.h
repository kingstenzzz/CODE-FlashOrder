#ifndef DAG_AUGMENTED_FAIRDAG_HS_H
#define DAG_AUGMENTED_FAIRDAG_HS_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace dag_augmented_fairdag_hs {

struct DagVertex {
    std::uint64_t vertex_id = 0;
    std::uint32_t round = 0;
    std::uint16_t proposer_id = 0;
    std::vector<std::uint64_t> strong_parents;
    std::vector<std::uint64_t> weak_parents;
    std::vector<std::uint64_t> local_order;
};

struct DagCut {
    std::uint32_t round = 0;
    std::vector<std::uint64_t> vertex_ids;
    std::uint64_t digest = 0;
};

class DagAugmentedFairDAGHS {
public:
    DagAugmentedFairDAGHS(std::size_t nreplicas = 0,
                          std::size_t nfaulty = 0,
                          double gamma = 1.0);

    void configure(std::size_t nreplicas, std::size_t nfaulty,
                   double gamma);
    bool add_vertex(const DagVertex &vertex, std::string *error = nullptr);
    bool certify_vertex(std::uint64_t vertex_id, std::size_t supporters,
                        std::string *error = nullptr);
    bool commit_cut(std::uint32_t round,
                    const std::vector<std::uint64_t> &vertex_ids,
                    DagCut *cut,
                    std::string *error = nullptr);
    /** Validate the canonical manifest carried in a HotStuff block. */
    static bool validate_manifest(
        const std::vector<std::uint8_t> &manifest,
        std::uint32_t *round,
        std::uint64_t *digest,
        std::vector<std::uint64_t> *vertex_ids,
        std::string *error = nullptr);
    std::vector<std::uint64_t> finalize_fair_order(
        const DagCut &cut, std::string *error = nullptr) const;

    std::size_t vertex_count() const { return vertices_.size(); }
    std::size_t certified_count() const { return certified_.size(); }
    std::size_t committed_cut_count() const { return committed_cuts_.size(); }

private:
    bool fail(std::string *error, const std::string &message) const;
    bool has_parent_closure(const DagVertex &vertex) const;
    static std::uint64_t digest_cut(std::uint32_t round,
                                    const std::vector<std::uint64_t> &ids);

    std::size_t nreplicas_ = 0;
    std::size_t nfaulty_ = 0;
    double gamma_ = 1.0;
    std::unordered_map<std::uint64_t, DagVertex> vertices_;
    std::unordered_set<std::uint64_t> certified_;
    std::unordered_set<std::uint64_t> committed_cuts_;
    std::unordered_map<std::uint32_t, std::unordered_set<std::uint16_t>>
        proposers_by_round_;
};

} // namespace dag_augmented_fairdag_hs

#endif // DAG_AUGMENTED_FAIRDAG_HS_H
