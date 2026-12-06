#!/usr/bin/env bash
# Manual XRPL *testnet* walkthrough for Trezor SignerList + multi-sign.
# Do not commit this file to trezor-firmware. It is a test script for 
# reviewers to run on their own. It uses the test all SLIP-14 seed for addresses
# used. 
#
# Host it as a gist (or a small sidecar repo) and link the raw URL from the
# firmware PR. Reviewers will not run it; tesSUCCESS hashes in the PR body
# are the proof.
#
# Needs: this-branch firmware emulator, debuglink optional,
#   export TREZOR_PATH=udp:127.0.0.1:<port>
#   MASTER_KEY_ADDRESS funded on https://s.altnet.rippletest.net:51234
#   all-all seed (paths below are SLIP-14 / m/44'/144'/...)
# Confirm every sign-tx on the device except the two "expect Failure" cases.
#
# Cases (in order):
#   1 create SignerListSet (master)
#   2 multi-sign Payment
#   3 multi-sign Payment + DestinationTag
#   4 plain Payment, no Multisign          - regression
#   5 Flags: 0 (firmware ORs tfFullyCanonicalSig)
#   6 Multisign Account == this key        - expect DataError
#   7 Cancel on co-sign warning            - expect Failure
#   8 master-signed SignerListSet replace
#   9 multi-sign SignerListSet replace
#  10 master-key delete list
#  11 re-install list
#  12 member-signed delete list
#
export TREZOR_PATH="${TREZOR_PATH:-udp:127.0.0.1:30100}"
H='Content-Type: application/json'
VALIDATOR_URL='https://s.altnet.rippletest.net:51234'

# Get features of 
# trezorctl get-features
SIGNER_1_PATH='m/44h/144h/0h/0/0'
SIGNER_1_ADDRESS=$(trezorctl ripple get-address -n $SIGNER_1_PATH)
echo "Signer 1 Address: ${SIGNER_1_ADDRESS}"

SIGNER_2_PATH='m/44h/144h/0h/0/1'
SIGNER_2_ADDRESS=$(trezorctl ripple get-address -n $SIGNER_2_PATH)
echo "Signer 2 Address: ${SIGNER_2_ADDRESS}"

SIGNER_3_PATH='m/44h/144h/0h/0/2'
SIGNER_3_ADDRESS=$(trezorctl ripple get-address -n $SIGNER_3_PATH)
echo "Signer 3 Address: ${SIGNER_3_ADDRESS}"

SIGNER_4_PATH='m/44h/144h/0h/0/3'
SIGNER_4_ADDRESS=$(trezorctl ripple get-address -n $SIGNER_4_PATH)
echo "Signer 4 Address: ${SIGNER_4_ADDRESS}"

MASTER_KEY_PATH='m/44h/144h/1h/0/0'
MASTER_KEY_ADDRESS=$(trezorctl ripple get-address -n $MASTER_KEY_PATH)
echo "Master Key Address: ${MASTER_KEY_ADDRESS}"

###################################################################################################################
# 1. Creating the SignerListSet Transaction to define the Signers List
# Testnet Record: https://testnet.xrpl.org/transactions/BBCFB30349771610EDA92C1679FBF5DE5C24ED604AEB01849522E4D374FD364B
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
echo "Master Key Account Sequence: ${MASTER_KEY_ACCOUNT_SEQUENCE}"

FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
echo "Network Fee: ${FEE}"

# Pull the current ledger sequence and add a set amount to it for the transaction to be accepted by the validator the signed transaction is submitted to.
ADDITIONAL_LEDGER_SEQUENCES=40
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + $ADDITIONAL_LEDGER_SEQUENCES))
echo "Last Ledger Sequence: ${LAST_LEDGER_SEQUENCE}"

# 2147483648 is 0x80000000 = XRPL tfFullyCanonicalSig. Assigned as FLAG_FULLY_CANONICAL in core/src/apps/ripple/helpers.py

cat > /tmp/sls.json <<EOF
{
  "TransactionType": "SignerListSet",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "SignerListSet": {
    "SignerQuorum": 3,
    "SignerEntries": [
      {"Account": "$SIGNER_1_ADDRESS", "SignerWeight": 2},
      {"Account": "$SIGNER_2_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_3_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_4_ADDRESS", "SignerWeight": 1}
    ]
  }
}
EOF
# Make sure JSON is valid
if ! python3 -m json.tool /tmp/sls.json >/dev/null; then
  echo "Signers List JSON is invalid"
  exit 1
fi
# Sign the SignerListSet Transaction
TRANSACTION_HEX=$(
  trezorctl ripple sign-tx -n $MASTER_KEY_PATH /tmp/sls.json | awk 'p{print; exit} /Serialized tx/{p=1}'                                                                                                                                                                                                                    
)
echo "HEX=${TRANSACTION_HEX}"

# Submit the serialized transaction to the Ledger Validator
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 2. Signing a Multi-Signature Transaction with the Signers List
# Testnet Record: https://testnet.xrpl.org/transactions/D588B8E19C3AE44A1B41C01C7275953CFD973BDE1480C2FCC45714CC7407F975
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
echo "Master Key Account Sequence: ${MASTER_KEY_ACCOUNT_SEQUENCE}"

BASE_FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
# Multi-signed fee is (N+1)*base_fee, N = signatures in Signers (must match number of signers below).
NUM_SIGNERS=2
FEE=$(( (NUM_SIGNERS + 1) * BASE_FEE ))
echo "Network base fee: ${BASE_FEE}; multi-sign Fee: ${FEE} (${NUM_SIGNERS}+1)*base"

ADDITIONAL_LEDGER_SEQUENCES=100
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + $ADDITIONAL_LEDGER_SEQUENCES))
echo "Last Ledger Sequence: ${LAST_LEDGER_SEQUENCE}"

cat > /tmp/pay-ms.json <<EOF                                                                                                                                                                                                                                       
{
  "TransactionType": "Payment",
  "Multisign": true,
  "Account": "$MASTER_KEY_ADDRESS",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "Payment": {
    "Amount": 1000000,
    "Destination": "$SIGNER_1_ADDRESS"
  }
}
EOF

cat > /tmp/xrpl_combine_signers.py <<'PY'
#!/usr/bin/env python3
"""Merge Trezor multi-sign blobs into one submit-able tx.

Nicer path: pip install xrpl-py, decode each hex, concat Signers, sort by
Account, encode. This file is stdlib-only and walks the same bytes Trezor
wrote (see core/src/apps/ripple/serialize.py).

XRPL field header: high nibble = type, low nibble = field key if key <= 15;
else type<<4 and a second byte for the key.

  F3       STArray  type=15 key=3   Signers
  F1       array end
  E0 10    STObject type=14 key=16  one Signer (key 16 needs two bytes)
  E1       object end
  73       VL       type=7  key=3   SigningPubKey
  74       VL       type=7  key=4   TxnSignature
  81       Account  type=8  key=1   then 1-byte length (0x14) + 20-byte AccountID

rippled requires Signers sorted by that AccountID. Prefix before F3 must be
identical on every blob (same Fee/Sequence/Flags/Payment/empty SigningPubKey).
"""
import sys

# serialize.py: _FIELD_TYPE_ARRAY=15, Signers key=3 -> (15<<4)|3
SF_SIGNERS = 0xF3
ARRAY_END = 0xF1  # _ARRAY_END_MARKER
# _FIELD_TYPE_OBJECT=14, Signer key=16 > 15 -> 0xE0, 0x10
SF_SIGNER = b"\xe0\x10"
OBJECT_END = 0xE1  # _OBJECT_END_MARKER
# _FIELD_TYPE_ACCOUNT=8, Account key=1 -> (8<<4)|1
SF_ACCOUNT = 0x81

def read_vl(data: bytes, i: int) -> tuple[bytes, int]:
    """serialize.write_bytes_varint: length < 192 is a single byte."""
    n = data[i]
    if n >= 192:
        raise SystemExit(f"VL length {n} >= 192 not handled")
    return data[i + 1 : i + 1 + n], i + 1 + n


def take_signer(rest: bytes) -> tuple[bytes, bytes, bytes]:
    """One Signer: e010, fields 73/74/81, e1. Do not scan for e1 (it can appear in DER)."""
    if rest[:2] != SF_SIGNER:
        raise SystemExit(f"bad Signer header {rest[:2].hex()} (want e010)")
    i = 2
    account = None
    while i < len(rest) and rest[i] != OBJECT_END:
        hdr = rest[i]
        i += 1
        ftype, fkey = hdr >> 4, hdr & 0x0F
        if fkey == 0:
            i += 1  # two-byte field key
        if ftype in (7, 8):  # VL or Account
            blob, i = read_vl(rest, i)
            if hdr == SF_ACCOUNT:
                account = blob
        else:
            raise SystemExit(f"unexpected Signer field type {ftype}")
    if i >= len(rest) or rest[i] != OBJECT_END:
        raise SystemExit("Signer missing E1 end")
    if account is None:
        raise SystemExit("Signer missing Account")
    body = rest[2:i]  # inside object, excluding e010 and e1
    return account, body, rest[i + 1 :]


def split(blob: bytes):
    """Prefix | F3 Signers...F1 | optional suffix (SignerListSet: F4 SignerEntries...F1)."""
    i = blob.index(bytes([SF_SIGNERS]))
    prefix, rest = blob[:i], blob[i + 1 :]
    signers = []
    while rest:
        if rest[0] == ARRAY_END:
            rest = rest[1:]
            break
        account, body, rest = take_signer(rest)
        signers.append((account, body))
    else:
        raise SystemExit("blob has no Signers array end (missing F1)")
    return prefix, signers, rest  # rest = suffix after Signers (may be empty)


def main():
    blobs = [bytes.fromhex(p.replace("\n", "")) for p in sys.argv[1:]]
    if len(blobs) < 2:
        raise SystemExit("usage: xrpl_combine_signers.py HEX1 HEX2 [HEX3 ...]")
    prefix0, suffix0, all_signers = None, None, []
    for b in blobs:
        prefix, signers, suffix = split(b)
        if prefix0 is None:
            prefix0, suffix0 = prefix, suffix
        elif prefix != prefix0 or suffix != suffix0:
            raise SystemExit("unsigned fields differ - same JSON for every sign-tx")
        all_signers.extend(signers)
    all_signers.sort(key=lambda s: s[0])  # AccountID bytes, not r-address
    out = bytearray(prefix0)
    out.append(SF_SIGNERS)
    for _account, body in all_signers:
        out.extend(SF_SIGNER)
        out.extend(body)
        out.append(OBJECT_END)
    out.append(ARRAY_END)
    out.extend(suffix0)
    print(out.hex())


if __name__ == "__main__":
    main()
PY

# Sign the Multi-Signature Transaction with wallets on the Signers List. Only need the number of signatures required 
# to sum over the Quorum value defined in the SignerListSet Transaction.
HEX1=$(trezorctl ripple sign-tx -n "$SIGNER_1_PATH" /tmp/pay-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX2=$(trezorctl ripple sign-tx -n "$SIGNER_2_PATH" /tmp/pay-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
# HEX3=$(trezorctl ripple sign-tx -n "$SIGNER_3_PATH" /tmp/pay-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
# HEX4=$(trezorctl ripple sign-tx -n "$SIGNER_4_PATH" /tmp/pay-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')

TRANSACTION_HEX=$(python3 /tmp/xrpl_combine_signers.py "$HEX1" "$HEX2" ) # "$HEX3" "$HEX4")
echo "$TRANSACTION_HEX"

env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 3. Multi-sign Payment with DestinationTag (same accounts; first Payment had no tag)
# Testnet Record: https://testnet.xrpl.org/transactions/73E2C93E044A1E6EFEB924B957518940095C8F55528A0973836D0BD9298C08AA
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
echo "Master Key Account Sequence: ${MASTER_KEY_ACCOUNT_SEQUENCE}"

BASE_FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
NUM_SIGNERS=2
FEE=$(( (NUM_SIGNERS + 1) * BASE_FEE ))
echo "Network base fee: ${BASE_FEE}; multi-sign Fee: ${FEE} (${NUM_SIGNERS}+1)*base"

CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "Last Ledger Sequence: ${LAST_LEDGER_SEQUENCE}"

cat > /tmp/pay-ms-tag.json <<EOF
{
  "TransactionType": "Payment",
  "Multisign": true,
  "Account": "$MASTER_KEY_ADDRESS",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "Payment": {
    "Amount": 1000000,
    "Destination": "$SIGNER_1_ADDRESS",
    "DestinationTag": 12345
  }
}
EOF

HEX1=$(trezorctl ripple sign-tx -n "$SIGNER_1_PATH" /tmp/pay-ms-tag.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX2=$(trezorctl ripple sign-tx -n "$SIGNER_2_PATH" /tmp/pay-ms-tag.json | awk 'p{print; exit} /Serialized tx/{p=1}')

TRANSACTION_HEX=$(python3 /tmp/xrpl_combine_signers.py "$HEX1" "$HEX2")
echo "$TRANSACTION_HEX"

env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 4. Plain Payment, no Multisign (master key). Regression: list must not break single-sign.
#    XRPL still allows the master key to submit while a SignerList exists (unless master is disabled).
#    Note: if the master key is disabled, then this transaction will fail with tefMASTER_DISABLED.
# Testnet Record: https://testnet.xrpl.org/transactions/E8DBB67FDC665262FF11196A3A22A9681253C91F690615340E143DE5162378C0
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "4 plain Payment: seq=${MASTER_KEY_ACCOUNT_SEQUENCE} fee=${FEE} last=${LAST_LEDGER_SEQUENCE}"

cat > /tmp/pay-plain.json <<EOF
{
  "TransactionType": "Payment",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "Payment": {
    "Amount": 1000000,
    "Destination": "$SIGNER_1_ADDRESS"
  }
}
EOF
TRANSACTION_HEX=$(
  trezorctl ripple sign-tx -n $MASTER_KEY_PATH /tmp/pay-plain.json | awk 'p{print; exit} /Serialized tx/{p=1}'
)
echo "HEX=${TRANSACTION_HEX}"
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 5. Flags: 0 - firmware does flags |= 0x80000000 (tfFullyCanonicalSig). Blob must still submit.
#    Serialized flags field is 22 80000000 even though JSON said 0.
# Testnet Record: https://testnet.xrpl.org/transactions/141CC815287A4B1B50A6D779C9A1C6DE5F85B9B99CB2852AD79C8F320DCCF43F
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
BASE_FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
NUM_SIGNERS=2
FEE=$(( (NUM_SIGNERS + 1) * BASE_FEE ))
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "5 Flags=0 multi-sign Payment: fee=${FEE} last=${LAST_LEDGER_SEQUENCE}"

cat > /tmp/pay-flags0.json <<EOF
{
  "TransactionType": "Payment",
  "Multisign": true,
  "Account": "$MASTER_KEY_ADDRESS",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 0,
  "Payment": {
    "Amount": 1000000,
    "Destination": "$SIGNER_1_ADDRESS"
  }
}
EOF
HEX1=$(trezorctl ripple sign-tx -n "$SIGNER_1_PATH" /tmp/pay-flags0.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX2=$(trezorctl ripple sign-tx -n "$SIGNER_2_PATH" /tmp/pay-flags0.json | awk 'p{print; exit} /Serialized tx/{p=1}')
TRANSACTION_HEX=$(python3 /tmp/xrpl_combine_signers.py "$HEX1" "$HEX2")
echo "HEX=${TRANSACTION_HEX}"
echo "Expect flags 2280000000 in blob (canonical OR). First 16 hex chars after 120000 should be 2280000000."
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 6. Multisign Account == signing key - firmware must refuse. Do not submit.
#    Expected: Failure / DataError: Multisign account must differ from signer
###################################################################################################################

SIGNER_1_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$SIGNER_1_ADDRESS","ledger_index":"validated"}]}
EOF
)
BASE_FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
NUM_SIGNERS=0
FEE=$(( (NUM_SIGNERS + 1) * BASE_FEE ))
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "5 Flags=0 multi-sign Payment: fee=${FEE} last=${LAST_LEDGER_SEQUENCE}"

cat > /tmp/pay-self.json <<EOF
{
  "TransactionType": "Payment",
  "Multisign": true,
  "Account": "$SIGNER_1_ADDRESS",
  "Fee": $FEE,
  "Sequence": $SIGNER_1_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "Payment": {
    "Amount": 1000000,
    "Destination": "$SIGNER_2_ADDRESS"
  }
}
EOF
echo "6 self-cosign: expect DataError (Account is this device's r-address)"
if trezorctl ripple sign-tx -n "$SIGNER_1_PATH" /tmp/pay-self.json; then
  echo "FAIL: firmware accepted self-cosign"
else
  echo "OK: self-cosign rejected"
fi

###################################################################################################################
# 7. Cancel on the co-sign WARNING (first screen: "Co-signing for another account...").
#    Tap Cancel / X. Do not confirm. Expected: Failure (Cancelled).
###################################################################################################################

echo "7 cancel: on the device, Cancel the WARNING. Do not confirm any later screen."
if trezorctl ripple sign-tx -n "$SIGNER_1_PATH" /tmp/pay-ms.json; then
  echo "FAIL: cancel produced a signature (you confirmed instead of cancelling)"
else
  echo "OK: cancelled"
fi

###################################################################################################################
# 8. Replace SignerList (master-signed). Same 4 members; quorum 3 -> 4.
#    Proves create/delete are not the only SignerListSet path.
# Testnet Record: https://testnet.xrpl.org/transactions/49D9C7C653C06AFBEBD7B648D495A1A956FE0E6B7AA63610C668253249688369
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "8 master replace list: quorum 4 seq=${MASTER_KEY_ACCOUNT_SEQUENCE}"

cat > /tmp/sls-replace-master.json <<EOF
{
  "TransactionType": "SignerListSet",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "SignerListSet": {
    "SignerQuorum": 4,
    "SignerEntries": [
      {"Account": "$SIGNER_1_ADDRESS", "SignerWeight": 2},
      {"Account": "$SIGNER_2_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_3_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_4_ADDRESS", "SignerWeight": 1}
    ]
  }
}
EOF
TRANSACTION_HEX=$(
  trezorctl ripple sign-tx -n $MASTER_KEY_PATH /tmp/sls-replace-master.json | awk 'p{print; exit} /Serialized tx/{p=1}'
)
echo "HEX=${TRANSACTION_HEX}"
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 9. Replace SignerList with the list itself (multi-sign). Quorum 4 -> 3.
#    Weight 2+1 (signers 1+2) meets quorum 4. Fee = (2+1)*base.
# Testnet Record: https://testnet.xrpl.org/transactions/1AE835B3B4A456CDA51E3F578D96E5AFBC914B1598CD3489E777D0A9B787FF48
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
BASE_FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
NUM_SIGNERS=3
FEE=$(( (NUM_SIGNERS + 1) * BASE_FEE ))
CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "9 multi-sign replace list: quorum 3 fee=${FEE}"

cat > /tmp/sls-replace-ms.json <<EOF
{
  "TransactionType": "SignerListSet",
  "Multisign": true,
  "Account": "$MASTER_KEY_ADDRESS",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "SignerListSet": {
    "SignerQuorum": 3,
    "SignerEntries": [
      {"Account": "$SIGNER_1_ADDRESS", "SignerWeight": 2},
      {"Account": "$SIGNER_2_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_3_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_4_ADDRESS", "SignerWeight": 1}
    ]
  }
}
EOF
HEX1=$(trezorctl ripple sign-tx -n "$SIGNER_1_PATH" /tmp/sls-replace-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX2=$(trezorctl ripple sign-tx -n "$SIGNER_2_PATH" /tmp/sls-replace-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX3=$(trezorctl ripple sign-tx -n "$SIGNER_3_PATH" /tmp/sls-replace-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
TRANSACTION_HEX=$(python3 /tmp/xrpl_combine_signers.py "$HEX1" "$HEX2" "$HEX3")
echo "HEX=${TRANSACTION_HEX}"
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF



###################################################################################################################
# 10. Clear the SignerList with the master key (single-sign, quorum 0, no entries)
# Testnet Record: https://testnet.xrpl.org/transactions/05F77441354A928051F8FF7254AC3357DC4309D29C41DB338500DF0A1AF27197
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
echo "Master Key Account Sequence: ${MASTER_KEY_ACCOUNT_SEQUENCE}"

FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
echo "Network Fee: ${FEE}"

CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "Last Ledger Sequence: ${LAST_LEDGER_SEQUENCE}"

cat > /tmp/sls-del-master.json <<EOF
{
  "TransactionType": "SignerListSet",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "SignerListSet": {
    "SignerQuorum": 0,
    "SignerEntries": []
  }
}
EOF
if ! python3 -m json.tool /tmp/sls-del-master.json >/dev/null; then
  echo "Signers List JSON is invalid"
  exit 1
fi
TRANSACTION_HEX=$(
  trezorctl ripple sign-tx -n $MASTER_KEY_PATH /tmp/sls-del-master.json | awk 'p{print; exit} /Serialized tx/{p=1}'
)
echo "HEX=${TRANSACTION_HEX}"

env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 11. Re-install the SignerList so the co-signer delete example still has a list to clear
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
echo "Master Key Account Sequence: ${MASTER_KEY_ACCOUNT_SEQUENCE}"

FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
echo "Network Fee: ${FEE}"

CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "Last Ledger Sequence: ${LAST_LEDGER_SEQUENCE}"

cat > /tmp/sls.json <<EOF
{
  "TransactionType": "SignerListSet",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "SignerListSet": {
    "SignerQuorum": 3,
    "SignerEntries": [
      {"Account": "$SIGNER_1_ADDRESS", "SignerWeight": 2},
      {"Account": "$SIGNER_2_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_3_ADDRESS", "SignerWeight": 1},
      {"Account": "$SIGNER_4_ADDRESS", "SignerWeight": 1}
    ]
  }
}
EOF
TRANSACTION_HEX=$(
  trezorctl ripple sign-tx -n $MASTER_KEY_PATH /tmp/sls.json | awk 'p{print; exit} /Serialized tx/{p=1}'
)
echo "HEX=${TRANSACTION_HEX}"

env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# 12. Clear the SignerList with the list itself (multi-sign, quorum 0, empty entries)
# Testnet Record: https://testnet.xrpl.org/transactions/254C0C92CC18130C411D812CB3172B558631AF07F3DEEFEC9DF6A5D7CE6EAA88
###################################################################################################################

MASTER_KEY_ACCOUNT_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["account_data"]["Sequence"])'
{"method":"account_info","params":[{"account":"$MASTER_KEY_ADDRESS","ledger_index":"validated"}]}
EOF
)
echo "Master Key Account Sequence: ${MASTER_KEY_ACCOUNT_SEQUENCE}"

BASE_FEE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["drops"]["open_ledger_fee"])'
{"method":"fee","params":[{}]}
EOF
)
NUM_SIGNERS=3
FEE=$(( (NUM_SIGNERS + 1) * BASE_FEE ))
echo "Network base fee: ${BASE_FEE}; multi-sign Fee: ${FEE} (${NUM_SIGNERS}+1)*base"

CURRENT_LEDGER_SEQUENCE=$(
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["ledger_current_index"])'
{"method":"ledger_current","params":[{}]}
EOF
)
LAST_LEDGER_SEQUENCE=$((CURRENT_LEDGER_SEQUENCE + ADDITIONAL_LEDGER_SEQUENCES))
echo "Last Ledger Sequence: ${LAST_LEDGER_SEQUENCE}"

cat > /tmp/sls-del-ms.json <<EOF
{
  "TransactionType": "SignerListSet",
  "Multisign": true,
  "Account": "$MASTER_KEY_ADDRESS",
  "Fee": $FEE,
  "Sequence": $MASTER_KEY_ACCOUNT_SEQUENCE,
  "LastLedgerSequence": $LAST_LEDGER_SEQUENCE,
  "Flags": 2147483648,
  "SignerListSet": {
    "SignerQuorum": 0,
    "SignerEntries": []
  }
}
EOF
if ! python3 -m json.tool /tmp/sls-del-ms.json >/dev/null; then
  echo "Signers List JSON is invalid"
  exit 1
fi


HEX2=$(trezorctl ripple sign-tx -n "$SIGNER_2_PATH" /tmp/sls-del-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX3=$(trezorctl ripple sign-tx -n "$SIGNER_3_PATH" /tmp/sls-del-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')
HEX4=$(trezorctl ripple sign-tx -n "$SIGNER_4_PATH" /tmp/sls-del-ms.json | awk 'p{print; exit} /Serialized tx/{p=1}')

TRANSACTION_HEX=$(python3 /tmp/xrpl_combine_signers.py "$HEX2" "$HEX3" "$HEX4")
echo "$TRANSACTION_HEX"

env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH /usr/bin/curl -sS -X POST "$VALIDATOR_URL" -H "$H" -d @- <<EOF
{"method":"submit","params":[{"tx_blob":"$TRANSACTION_HEX"}]}
EOF

###################################################################################################################
# References
##################################################################################################################
# https://xrpl.org/docs/concepts/accounts/multi-signing
# https://xrpl.org/docs/tutorials/best-practices/key-management/set-up-multi-signing
# https://xrpl.org/docs/tutorials/best-practices/key-management/send-a-multi-signed-transaction
# https://xrpl.org/docs/concepts/transactions/transaction-cost