#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost}"
LINKS_ENDPOINT="${BASE_URL}/api/links"
REDIRECT_ENDPOINT="${BASE_URL}"
REQUESTS=${1:-100}
CONCURRENCY=${2:-10}
TEMP_DIR=$(mktemp -d)

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

echo -e "${BOLD}${CYAN}=== Campaign Link Shortener — Performance Benchmark ===${NC}"
echo -e "Target:      ${BASE_URL}"
echo -e "Requests:    ${REQUESTS}"
echo -e "Concurrency: ${CONCURRENCY}"
echo ""

# --- Phase 1: Link Creation ---
echo -e "${BOLD}${CYAN}Phase 1: Creating short links...${NC}"
SHORT_CODES=()
for i in $(seq 1 10); do
    PAYLOAD=$(printf '{"url":"https://example.com/campaign/%d","campaign":"bench_%d"}' "$i" "$i")
    RESP=$(curl -s -w "\n%{http_code}" -X POST "$LINKS_ENDPOINT" \
        -H "Content-Type: application/json" \
        -d "$PAYLOAD")
    HTTP_CODE=$(echo "$RESP" | tail -1)
    if [ "$HTTP_CODE" = "201" ]; then
        CODE=$(echo "$RESP" | head -1 | python3 -c "import sys,json; print(json.load(sys.stdin)['short_code'])")
        SHORT_CODES+=("$CODE")
        echo -e "  ${GREEN}✓${NC} /${CODE}"
    else
        echo -e "  ${RED}✗${NC} Failed (HTTP $HTTP_CODE)"
    fi
done
echo ""

# --- Phase 2: Redirect latency ---
echo -e "${BOLD}${CYAN}Phase 2: Measuring redirect latency...${NC}"
if [ ${#SHORT_CODES[@]} -eq 0 ]; then
    echo -e "  ${RED}No links created. Skipping redirect test.${NC}"
else
    LATENCY_FILE="$TEMP_DIR/latencies.txt"
    > "$LATENCY_FILE"

    CODE_IDX=0
    for i in $(seq 1 "$REQUESTS"); do
        CODE="${SHORT_CODES[$((CODE_IDX % ${#SHORT_CODES[@]}))]}"
        CODE_IDX=$((CODE_IDX + 1))

        curl -s -o /dev/null -w "%{time_total}" \
            "${REDIRECT_ENDPOINT}/${CODE}" >> "$LATENCY_FILE" &
        if [ $((i % CONCURRENCY)) -eq 0 ]; then
            wait
        fi
    done
    wait

    echo ""
    echo -e "${BOLD}Redirect Latency Results:${NC}"
    awk '{ sum += $1; count++ }
         END {
             avg = sum / count * 1000
             printf "  %-12s %d ms\n", "Average:", avg
         }' "$LATENCY_FILE"

    sort -n "$LATENCY_FILE" | awk -v r="$REQUESTS" '
         NR==1 { first=$1 }
         { buf[NR]=$1; sum+=$1 }
         END {
             p50 = buf[int(r*0.5)] * 1000
             p95 = buf[int(r*0.95)] * 1000
             p99 = buf[int(r*0.99)] * 1000
             min_v = first * 1000
             max_v = buf[r] * 1000
             printf "  %-12s %d ms\n", "Min:", min_v
             printf "  %-12s %d ms\n", "Max:", max_v
             printf "  %-12s %d ms\n", "p50:", p50
             printf "  %-12s %d ms\n", "p95:", p95
             printf "  %-12s %d ms\n", "p99:", p99
         }'
    echo ""
fi

# --- Phase 3: Throughput ---
echo -e "${BOLD}${CYAN}Phase 3: Throughput (sequential redirects)...${NC}"
if [ ${#SHORT_CODES[@]} -eq 0 ]; then
    echo -e "  ${RED}No links. Skipping.${NC}"
else
    START=$(date +%s%N)
    for i in $(seq 1 "$REQUESTS"); do
        CODE="${SHORT_CODES[$((i % ${#SHORT_CODES[@]}))]}"
        curl -s -o /dev/null "${REDIRECT_ENDPOINT}/${CODE}"
    done
    END=$(date +%s%N)
    ELAPSED_MS=$(( (END - START) / 1000000 ))
    RPS=$(( REQUESTS * 1000 / (ELAPSED_MS + 1) ))
    echo -e "  Total requests: ${REQUESTS}"
    echo -e "  Total time:     ${ELAPSED_MS} ms"
    echo -e "  Throughput:     ~${RPS} req/s"
fi
echo ""

# --- Phase 4: Analytics ---
echo -e "${BOLD}${CYAN}Phase 4: Analytics check...${NC}"
if [ ${#SHORT_CODES[@]} -gt 0 ]; then
    for CODE in "${SHORT_CODES[@]}"; do
        RESP=$(curl -s "${LINKS_ENDPOINT}/${CODE}/analytics")
        CLICKS=$(echo "$RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('analytics',{}).get('clicks','0'))")
        echo -e "  /${CODE} → ${CLICKS} clicks"
    done
fi

# Cleanup
rm -rf "$TEMP_DIR"

echo ""
echo -e "${BOLD}${GREEN}Benchmark complete.${NC}"
