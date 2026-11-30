#include "hotstuff/dag_augmented_fairdag_hs.h"

#include <algorithm>
#include <set>

#include "fairdag_rl_core.h"

namespace dag_augmented_fairdag_hs {

DagAugmentedFairDAGHS::DagAugmentedFairDAGHS(std::size_t nreplicas,
                                             std::size_t nfaulty,
                                             double gamma) {
    configure(nreplicas, nfaulty, gamma);
}

void DagAugmentedFairDAGHS::configure(std::size_t nreplicas,
                                      std::size_t nfaulty,
                                      double gamma) {
    nreplicas_ = nreplicas;
    nfaulty_ = nfaulty;
    gamma_ = gamma;
    vertices_.clear();
    certified_.clear();
    committed_cuts_.clear();
    proposers_by_round_.clear();
}

bool DagAugmentedFairDAGHS::fail(std::string *error,
                                 const std::string &message) const {
    if (error != nullptr) *error = message;
    return false;
}

bool DagAugmentedFairDAGHS::has_parent_closure(const DagVertex &vertex) const {
    if (vertex.round == 0)
        return vertex.strong_parents.empty() && vertex.weak_parents.empty();

    std::set<std::uint64_t> strong(vertex.strong_parents.begin(),
                                   vertex.strong_parents.end());
    std::set<std::uint64_t> weak(vertex.weak_parents.begin(),
                                 vertex.weak_parents.end());
    if (strong.size() < nreplicas_ - nfaulty_ || weak.size() > nfaulty_)
        return false;
    for (const auto parent_id : strong) {
        auto it = vertices_.find(parent_id);
        if (it == vertices_.end() || it->second.round + 1 != vertex.round)
            return false;
    }
    for (const auto parent_id : weak) {
        auto it = vertices_.find(parent_id);
        if (it == vertices_.end() || it->second.round >= vertex.round)
            return false;
    }
    return true;
}

bool DagAugmentedFairDAGHS::add_vertex(const DagVertex &vertex,
                                       std::string *error) {
    if (nreplicas_ == 0 || nfaulty_ >= nreplicas_)
        return fail(error, "invalid committee configuration");
    if (vertex.proposer_id >= nreplicas_)
        return fail(error, "proposer id is outside the committee");
    if (vertices_.find(vertex.vertex_id) != vertices_.end())
        return fail(error, "duplicate vertex id");
    if (proposers_by_round_[vertex.round].count(vertex.proposer_id) != 0)
        return fail(error, "proposer already emitted a vertex in this round");
    if (!has_parent_closure(vertex))
        return fail(error, "invalid parent closure or edge count");

    if (vertex.round > 0) {
        bool proposer_seen_previous_round = false;
        bool self_chain = false;
        for (const auto parent_id : vertex.strong_parents) {
            auto it = vertices_.find(parent_id);
            if (it != vertices_.end() &&
                it->second.round + 1 == vertex.round) {
                if (it->second.proposer_id == vertex.proposer_id) {
                    proposer_seen_previous_round = true;
                    self_chain = true;
                    break;
                }
            }
        }
        // The current HotStuff adapter may commit an n-f subset of replica
        // rows. A proposer absent from the previous committed subset cannot
        // have a self-chain there; require the chain only when that proposer
        // was actually represented in the previous cut.
        for (const auto &entry : vertices_) {
            if (entry.second.round + 1 == vertex.round &&
                entry.second.proposer_id == vertex.proposer_id) {
                proposer_seen_previous_round = true;
                break;
            }
        }
        if (proposer_seen_previous_round && !self_chain)
            return fail(error, "missing proposer self-chain strong edge");
    }

    vertices_.emplace(vertex.vertex_id, vertex);
    proposers_by_round_[vertex.round].insert(vertex.proposer_id);
    return true;
}

bool DagAugmentedFairDAGHS::certify_vertex(std::uint64_t vertex_id,
                                           std::size_t supporters,
                                           std::string *error) {
    if (vertices_.find(vertex_id) == vertices_.end())
        return fail(error, "cannot certify an unknown vertex");
    if (supporters < nreplicas_ - nfaulty_)
        return fail(error, "availability certificate is below n-f");
    certified_.insert(vertex_id);
    return true;
}

std::uint64_t DagAugmentedFairDAGHS::digest_cut(
    std::uint32_t round, const std::vector<std::uint64_t> &ids) {
    std::uint64_t h = 1469598103934665603ULL ^ round;
    for (const auto id : ids) {
        h ^= id + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
        h *= 1099511628211ULL;
    }
    return h;
}

bool DagAugmentedFairDAGHS::validate_manifest(
    const std::vector<std::uint8_t> &manifest,
    std::uint32_t *round,
    std::uint64_t *digest,
    std::vector<std::uint64_t> *vertex_ids,
    std::string *error) {
    auto fail_manifest = [error](const std::string &message) {
        if (error != nullptr) *error = message;
        return false;
    };
    if (manifest.empty()) return true;
    if (manifest.size() < 4 + 4 + 8 + 4)
        return fail_manifest("DAG manifest is truncated");
    if (manifest[0] != 'D' || manifest[1] != 'A' || manifest[2] != 'G' ||
        manifest[3] != 1)
        return fail_manifest("unknown DAG manifest version");
    std::size_t pos = 4;
    auto read_u32 = [&manifest, &pos](std::uint32_t *out) {
        if (pos + 4 > manifest.size()) return false;
        std::uint32_t value = 0;
        for (int i = 0; i < 4; ++i)
            value |= static_cast<std::uint32_t>(manifest[pos++]) << (8 * i);
        *out = value;
        return true;
    };
    auto read_u64 = [&manifest, &pos](std::uint64_t *out) {
        if (pos + 8 > manifest.size()) return false;
        std::uint64_t value = 0;
        for (int i = 0; i < 8; ++i)
            value |= static_cast<std::uint64_t>(manifest[pos++]) << (8 * i);
        *out = value;
        return true;
    };
    std::uint32_t parsed_round = 0;
    std::uint64_t parsed_digest = 0;
    std::uint32_t count = 0;
    if (!read_u32(&parsed_round) || !read_u64(&parsed_digest) ||
        !read_u32(&count))
        return fail_manifest("DAG manifest header is truncated");
    if (count == 0 || count > 1000000)
        return fail_manifest("invalid DAG manifest vertex count");
    if (pos + static_cast<std::size_t>(count) * 8 != manifest.size())
        return fail_manifest("DAG manifest has an invalid length");
    std::vector<std::uint64_t> ids;
    ids.reserve(count);
    for (std::uint32_t i = 0; i < count; ++i) {
        std::uint64_t id = 0;
        if (!read_u64(&id)) return fail_manifest("DAG manifest is truncated");
        ids.push_back(id);
    }
    if (!std::is_sorted(ids.begin(), ids.end()) ||
        std::adjacent_find(ids.begin(), ids.end()) != ids.end())
        return fail_manifest("DAG manifest vertex ids are not canonical");
    if (digest_cut(parsed_round, ids) != parsed_digest)
        return fail_manifest("DAG manifest digest mismatch");
    if (round != nullptr) *round = parsed_round;
    if (digest != nullptr) *digest = parsed_digest;
    if (vertex_ids != nullptr) *vertex_ids = std::move(ids);
    return true;
}

bool DagAugmentedFairDAGHS::commit_cut(
    std::uint32_t round, const std::vector<std::uint64_t> &vertex_ids,
    DagCut *cut, std::string *error) {
    if (cut == nullptr)
        return fail(error, "cut output must not be null");
    if (vertex_ids.empty())
        return fail(error, "cannot commit an empty DAG cut");

    std::vector<std::uint64_t> ids = vertex_ids;
    std::sort(ids.begin(), ids.end());
    if (std::adjacent_find(ids.begin(), ids.end()) != ids.end())
        return fail(error, "DAG cut contains duplicate vertex ids");
    for (const auto id : ids) {
        auto it = vertices_.find(id);
        if (it == vertices_.end())
            return fail(error, "DAG cut references an unknown vertex");
        if (it->second.round != round)
            return fail(error, "DAG cut mixes rounds");
        if (certified_.count(id) == 0)
            return fail(error, "DAG cut contains an uncertified vertex");
    }
    cut->round = round;
    cut->vertex_ids = ids;
    cut->digest = digest_cut(round, ids);
    committed_cuts_.insert(cut->digest);
    return true;
}

std::vector<std::uint64_t> DagAugmentedFairDAGHS::finalize_fair_order(
    const DagCut &cut, std::string *error) const {
    if (committed_cuts_.count(cut.digest) == 0) {
        if (error != nullptr) *error = "cut was not committed by HotStuff adapter";
        return {};
    }

    std::set<std::uint64_t> tx_set;
    std::vector<std::vector<std::uint64_t>> rows;
    rows.reserve(cut.vertex_ids.size());
    for (const auto vertex_id : cut.vertex_ids) {
        auto it = vertices_.find(vertex_id);
        if (it == vertices_.end()) {
            if (error != nullptr) *error = "committed cut lost a vertex";
            return {};
        }
        rows.push_back(it->second.local_order);
        tx_set.insert(it->second.local_order.begin(), it->second.local_order.end());
    }

    const std::vector<std::uint64_t> txs(tx_set.begin(), tx_set.end());
    std::unordered_map<std::uint64_t, std::size_t> index;
    for (std::size_t i = 0; i < txs.size(); ++i) index[txs[i]] = i;
    const std::size_t m = txs.size();
    std::vector<long long> weights(m * m, 0);
    for (const auto &row : rows) {
        std::vector<std::uint64_t> unique;
        std::unordered_set<std::uint64_t> seen;
        for (const auto tx : row) {
            if (seen.insert(tx).second) unique.push_back(tx);
        }
        for (std::size_t i = 0; i < unique.size(); ++i)
            for (std::size_t j = i + 1; j < unique.size(); ++j)
                weights[index.at(unique[i]) * m + index.at(unique[j])]++;
    }

    const auto ordered_indices = fairdag_rl_core::upstream_order(
        weights, m, static_cast<int>(nfaulty_));
    std::vector<std::uint64_t> output;
    output.reserve(ordered_indices.size());
    for (const int idx : ordered_indices)
        output.push_back(txs.at(static_cast<std::size_t>(idx)));
    return output;
}

} // namespace dag_augmented_fairdag_hs
