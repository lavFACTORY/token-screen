# SPDX-License-Identifier: MIT
# Network table and the shared readers for the RESULT line, sourced by screen.sh and screen-all.sh.

# rpc_url <network> prints the endpoint, taking an override from the environment when set.
rpc_url() {
  case "$1" in
    robinhood) printf '%s' "${ROBINHOOD_RPC_URL:-https://rpc.mainnet.chain.robinhood.com}" ;;
    base)      printf '%s' "${BASE_RPC_URL:-https://mainnet.base.org}" ;;
    arbitrum)  printf '%s' "${ARBITRUM_RPC_URL:-https://arb1.arbitrum.io/rpc}" ;;
    bsc)       printf '%s' "${BSC_RPC_URL:-https://bsc-dataseed.bnbchain.org}" ;;
    mainnet)   printf '%s' "${MAINNET_RPC_URL:-https://ethereum-rpc.publicnode.com}" ;;
    *)         printf '' ;;
  esac
}

# chain_id <network> prints the chain id the screener should expect.
chain_id() {
  case "$1" in
    robinhood) printf 4663 ;;
    base)      printf 8453 ;;
    arbitrum)  printf 42161 ;;
    bsc)       printf 56 ;;
    mainnet)   printf 1 ;;
    *)         printf '' ;;
  esac
}

# known_network <network> is true when the name is one of the five.
known_network() {
  case "$1" in
    robinhood|base|arbitrum|bsc|mainnet) return 0 ;;
    *) return 1 ;;
  esac
}

# The screener and the fork test each print one RESULT line per run, as space separated key=value
# pairs, and a caller that reads several lines for one token keeps the last value of every key. That
# is the only contract between the scripts: no caller parses the human report, and a new key can be
# added by the emitter without touching this side.
#
#   RESULT token=<addr> symbol=<sym> proxy=<none|clone|erc1967|zeppelinos|beacon|custom|unknown>
#          admin=<none|owner|roles|owner+roles|unknown> diamond=<0|1> hooks=<0|1> pausable=<0|1>
#          burn=<na|ok|blocked|unknown> fee_bps=<na|unknown|N> err=<-|rpc|chain|nocode|notoken>
# and screen-all.sh repeats those facts, symbol included, and adds net=<network>
#          test=<Success|Failure|Skipped> block=<N> fee_addr=<addr> status=<CLEAN|WARN|FAIL>
#          to the line it prints per row.
#
# The fork test does not print a RESULT line: it emits a ScreenResult event and screen-all.sh reads
# it out of the JSON that forge serializes, which is why the fee and the burn can be
# folded in without either side parsing the other's text.

# result_fields reads that stream on stdin and prints one tab separated row in a fixed order:
# symbol, proxy, admin, diamond, hooks, pausable, burn, fee_bps, err. A key that never appeared stays "-", so a caller
# never sed's a single key out of a line and a missing line cannot look like a field with a value.
result_fields() {
  awk '
    /^RESULT / {
      for (i = 2; i <= NF; i++) {
        eq = index($i, "=")
        if (eq > 1) value[substr($i, 1, eq - 1)] = substr($i, eq + 1)
      }
    }
    END {
      n = split("symbol~proxy~admin~diamond~hooks~pausable~burn~fee_bps~err", key, "~")
      for (i = 1; i <= n; i++) printf "%s\t", (key[i] in value ? value[key[i]] : "-")
      printf "\n"
    }
  '
}

# JQ_READ turns the JSON that forge serialized into one tab separated row: status, fork block,
# fee_bps word, burn word, amount word, received word, fabricated word, payer.
#
# The channel does not matter to this reader: --json-file writes that JSON to a file on 1.10 and
# later, --json prints the same JSON to stdout on 1.7.x and on 1.10 alike. What matters is that the
# run used -vv, because below verbosity 2 forge empties every log before serializing it.
#
# The file is a map of suite name to SuiteResult, each holding test_results keyed by function
# signature, and the log entries carry address, topics and data. The two helpers accept both the flat
# shape (topics and data on the log) and a nested one: the schema is not documented anywhere, and a
# silent miss here would read as a clean token. The reader lives in this file so that selftest.sh can
# exercise it against a synthetic result without a chain.
# The topic0 of the two events TokenScreen emits, as keccak256 of the event signature:
#   ScreenResult(address,uint256,bool)
#   ScreenProbe(address,address,uint256,uint256,bool)
#
# They are constants and not a call to cast sig-event, because a reader that fails to compute them
# would read nothing and quietly report nothing: the values were computed with an independent keccak256
# implementation checked against keccak256("") and keccak256("Transfer(address,address,uint256)"), and
# screen-all.sh cross checks them against cast sig-event when that command is available. Renaming or
# reordering a field in an event means regenerating both, and the cross check is what makes that loud.
SIG_SCREEN_RESULT='0x682f7921ad08c57d5865085ca69e9109d273c66b6686cf54173f62b295010166'
SIG_SCREEN_PROBE='0xbe37aaeb4887bdd9d9ea7aa57acb61f27eef183677e1fa9f3a2fbb689c5847f8'

JQ_READ=$(cat <<'JQ'
def topics: (.topics // (.data.topics?) // []);
def hexdata: (if (.data | type) == "string" then .data else (.data.data // "") end);
def pick($sig): ([.[] | select((((.topics // [])[0] // "") | ascii_downcase) == $sig)] | (first // null));
def word($log; $i): (($log | hexdata)[2 + $i * 64:2 + $i * 64 + 64] // "-");
([.[]? | .test_results? // {} | to_entries[]? | select(.key | startswith("test_screen")) | .value]
  | (first // null)) as $t
| if $t == null then ["norslt", "-", "-", "-", "-", "-", "-", "-"]
  else
    (($t.logs // []) | pick($sr)) as $r
    | (($t.logs // []) | pick($sp)) as $p
    | [ ($t.status // "?"),
        ($t.fork_block_number // "-"),
        (if $r == null then "-" else word($r; 0) end),
        (if $r == null then "-" else word($r; 1) end),
        (if $p == null then "-" else word($p; 0) end),
        (if $p == null then "-" else word($p; 1) end),
        (if $p == null then "-" else word($p; 2) end),
        (if $p == null then "-" else (($p | topics)[2] // "-") end) ]
  end
| @tsv
JQ
)

# word_dec <32 byte hex word> prints the decimal value, or fails when the word is malformed or does
# not fit in 64 bits. Values that large are not fees: they only reach the cosmetic fields.
word_dec() {
  local s
  s=$(printf '%s' "$1" | tr 'A-F' 'a-f')
  [ "${#s}" = 64 ] || return 1
  case "$s" in
    *[!0-9a-f]*) return 1 ;;
  esac
  [ "${s:0:48}" = "000000000000000000000000000000000000000000000000" ] || return 1
  printf '%d' "0x${s:48}"
}

# status_of <proxy> <admin> <diamond> <hooks> <pausable> <burn> <fee_bps> <err> prints CLEAN, WARN or FAIL.
# The verdict is computed here and nowhere else: the facts and the fork measurement arrive from two
# different runs, so a status baked into the screener would be missing the fee every time.
status_of() {
  local proxy="$1" admin="$2" diamond="$3" hooks="$4" pausable="$5" burn="$6" fee="$7" err="$8"
  # a run that did not finish has no clean token behind it
  [ "$err" = '-' ] || { printf FAIL; return 0; }
  case "$burn" in
    blocked) printf FAIL; return 0 ;;
  esac
  case "$fee" in
    na|'-'|'') ;;                       # no holder: not measured and nothing claimed
    unknown) printf WARN; return 0 ;;   # a measurement was expected and did not arrive: a skipped
                                        # fork test, or one that reported nothing
    *[!0-9]*) printf WARN; return 0 ;;
    *) [ "$fee" = 0 ] || { printf FAIL; return 0; } ;;
  esac
  case "$proxy" in
    unknown) printf FAIL; return 0 ;;
    none) ;;
    *) printf WARN; return 0 ;;         # the code behind the token can be replaced
  esac
  case "$admin" in
    unknown) printf FAIL; return 0 ;;
    none) ;;
    *) printf WARN; return 0 ;;         # someone can still call a setter
  esac
  [ "$diamond" = 1 ] && { printf WARN; return 0; }
  [ "$hooks" = 1 ] && { printf WARN; return 0; }
  # the pause switch is a risk on its own: a token whose pauser is neither owner() nor a role would
  # otherwise look clean while its transfers can be stopped, so it is a separate field and not a note
  [ "$pausable" = 1 ] && { printf WARN; return 0; }
  printf CLEAN
}

# fee_percent <fee_bps> prints the fee as percent with two decimals, or - when it was not measured.
fee_percent() {
  case "$1" in
    ''|'-'|na|unknown) printf -- '-' ;;
    *) awk -v b="$1" 'BEGIN { printf "%.2f", b / 100 }' ;;
  esac
}
