# Canister — P2P File Sharing: Future Work

## Overview

Extend Canister from a local video management tool into a friend-to-friend (F2F) peer-to-peer file sharing network. The design prioritises privacy (frustrating network mapping by adversaries) while enabling efficient file discovery and transfer across peers.

## Network Model

- Friend-to-friend topology: each node connects only to explicitly trusted peers.
- No central server. Peers discover content through their friends, and friends-of-friends up to a configurable depth.
- Files propagate through the network as advertisements and requests relayed between peers.

## File Discovery — Layered Approach

### Layer 1: Browsable File Listings (MVP)

- Full metadata file listings shared at shallow depth (depth 1, maybe 2).
- Each peer publishes its catalogue to its direct friends.
- Friends re-advertise listings to their friends, incrementing a depth counter.
- Each relaying node applies its own depth policy — if the listing exceeds the node's max relay depth, it doesn't propagate further.
- This is the core experience: "see what your friends and friends-of-friends have."

### Layer 2: Structured ID Search (Future)

- For deeper network reach, use bloom filters keyed on structured identifiers (Wikidata, TMDB, IMDB, MusicBrainz IDs).
- Bloom filters are compact probabilistic summaries — they answer "does anyone deeper in the network probably have this title?" without exposing full file listings.
- Bloom filters can be layered by depth: higher depth = smaller filter with higher false positive rate, trading accuracy for propagation cost.
- False positives are harmless — a request simply comes back empty.
- Cannot be enumerated/browsed, only queried for known items. Users need to know what they're looking for (e.g. via public databases like TMDB).

### Layer 3: Content Hashing (Internal Only)

- Content hashes (e.g. SHA256) are used at the transport layer for integrity verification and deduplication.
- Not exposed as a user-facing search mechanism — nobody searches by hash.
- Essential plumbing for the request dedup scheme described below.

## Deduplication — Request-Side Design

### The Problem

When multiple peers relay the same file from the same source, the requesting node should avoid downloading the same content through multiple paths (wasting the source's upload bandwidth).

### Solution: Request Hash

- The requesting node (A) generates a stable `node_hash` (rotated periodically, e.g. weekly, to limit profiling).
- When A wants a file, it creates a `request_hash = HASH(content_hash + node_hash)`.
- This request propagates through the network toward the source.
- The source node (Z) receives the same request hash arriving via multiple relay paths and can deduplicate — choosing one path, round-robining, or splitting chunks across paths.

### Privacy Properties

- Z cannot reverse the request hash to identify A.
- Z can observe that multiple of its direct friends are relaying for the same requester (passive topology discovery).
- Rotating the `node_hash` periodically limits Z's ability to profile A's requests across time.
- This passive discovery is considered an acceptable tradeoff — it's strictly better than active discovery schemes where an adversary must probe the network.

### Previous Approaches Considered and Rejected

- **Ephemeral propagation tokens (origin-side dedup):** A's upstream source mints a UUID with a TTL, relays propagate it downstream. The requesting node deduplicates by matching tokens. Problem: token rotation across time windows causes dedup failures for large/slow transfers. Overlapping windows (new token issued every TTL/2) mitigate but don't eliminate cross-window correlation failures.
- Request-side dedup is superior because the source node has full information to deduplicate correctly.

## Depth Control

- Depth information flows with file advertisements, not with requests.
- When a source advertises a file, it includes depth 0. Each relay increments the depth before re-advertising.
- Each relay node applies its own policy on maximum relay depth — if a listing is too deep, the relay simply doesn't advertise it further.
- This prevents unnecessary request propagation: if a listing is never advertised, no request is ever created for it.
- Depth is a privacy/efficiency tradeoff: deeper reach means larger anonymity sets but more metadata propagation.

## Propagation & Synchronisation

- No requirement for real-time sync. Slightly stale catalogues (minutes) are acceptable for video/media content.
- Peers poll each other on a schedule, or use webhook notifications to trigger catalogue refreshes.
- Rails background jobs handle catalogue pulls and index updates.
- This keeps the architecture simple and within Rails' natural request-response model. Persistent connections and real-time sync are unnecessary optimisation for the expected network size (dozens of nodes).

## Architecture

- **Rails app:** local web UI, video catalogue management, metadata, user-facing browsing and search.
- **Background jobs:** peer catalogue sync (polling + webhook-triggered), bloom filter generation, depth-limited listing propagation.
- **Database:** shared between the UI and the sync layer. Stores local files, peer listings, depth metadata, bloom filters.
- No separate daemon needed at this scale. If persistent connections become necessary later, that can be extracted into a separate process sharing the same database.

## Open Problems

### NAT Traversal

The biggest infrastructure challenge. Webhooks and polling require peers to be reachable via HTTP. Options:

- Manual port forwarding (technical users only).
- Tailscale / ZeroTier / WireGuard overlay networks.
- Relay/punch-through service (adds centralisation).
- This is the primary blocker for non-technical users.

### Bloom Filter Maintenance

- Filters need rebuilding when underlying listings change.
- Propagation cost at deeper depths needs measurement with real network sizes.
- Optimal filter size vs false positive rate per depth level is TBD.

### Structured ID Mapping

- Mapping local files to TMDB/IMDB/Wikidata/MusicBrainz IDs requires either manual tagging or automated matching.
- Quality of this mapping directly affects search reliability at deeper depths.

### Network Scale Limits

- Full file listings at depth 2+ grow exponentially with friend count and library size.
- Rough estimate: 5 friends, 1000 files each, depth 4 = ~625,000 listings (before overlap dedup).
- Bloom filters at deeper depths and shallow full-listing cutoffs are the mitigation, but real-world limits need testing.

## Build Order

1. Local video management (current state — existing Rails app).
2. Depth 1 file listing exchange between direct peers (polling + webhooks).
3. Depth 2 file listing propagation with depth policy enforcement.
4. Request-hash dedup for multi-path downloads.
5. Structured ID bloom filters for deeper search.
6. Node hash rotation and privacy tuning.
