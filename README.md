# trezor-xrpl

Manual **XRPL testnet** walkthroughs for Trezor Core firmware work that is **not** in Trezor Suite yet.

This is **not** [trezor-firmware](https://github.com/trezor/trezor-firmware).

| Folder | Firmware slice |
|---|---|
| [`multi-sig/`](multi-sig/) | SignerListSet + co-sign as a list member (`RippleSignTx`) |
| `regular-key/` | SetRegularKey (planned) |
| `disable-account/` | Disable master key / related (planned) |

Paths use the public SLIP-14 seed (`all all all...`) and funded using [XRP Faucets](https://xrpl.org/resources/dev-tools/xrp-faucets). No mainnet keys.

## `multi-sig/`

Trezor Core, v2.13.1, today signs XRPL Payment and AccountDelete only. This folder exercises the firmware that adds:

1. **SignerListSet** (create / replace / delete) for `m/44'/144'/...`
2. **Co-sign** (`Multisign` + `Account`, SMT, empty `SigningPubKey`, one-entry `Signers[]`)

Host merges Signers (sorted by AccountID) and `submit`s. Devices never talk to rippled.

```
multi-sig/
  host/test_multi_sig_ripple_xrpl.sh
  gifs/
```

### Emulator

From a `trezor-firmware` checkout on the feature branch (nix-shell + `.venv`):

```sh
xtask build firmware --emulator -m T3T1 -p test-live
./core/emu.py -h -p slip14 -P 30100 --slip0014
export TREZOR_PATH=udp:127.0.0.1:30100
```

Fund `m/44h/144h/1h/0/0` on [altnet](https://s.altnet.rippletest.net:51234) (faucet). Then:

```sh
bash multi-sig/host/test_multi_sig_ripple_xrpl.sh
```

Confirm every `sign-tx` except cases 6 (self-cosign `DataError`) and 7 (cancel). On Safe 5 / Safe 7 the co-sign warning is **Continue anyway?** then Cancel on the next screen.

Same MicroPython on all Core models. Re-running the script on T2T1 / T3B1 / T3W1 is optional; device UI tests live in `trezor-firmware`.

### Cases

| # | What | Testnet |
|---|---|---|
| 1 | Master SignerListSet create | [BBCFB303...](https://testnet.xrpl.org/transactions/BBCFB30349771610EDA92C1679FBF5DE5C24ED604AEB01849522E4D374FD364B) |
| 2 | Multi-sign Payment | [D588B8E1...](https://testnet.xrpl.org/transactions/D588B8E19C3AE44A1B41C01C7275953CFD973BDE1480C2FCC45714CC7407F975) |
| 3 | Multi-sign Payment + DestinationTag | [73E2C93E...](https://testnet.xrpl.org/transactions/73E2C93E044A1E6EFEB924B957518940095C8F55528A0973836D0BD9298C08AA) |
| 4 | Plain Payment (no `Multisign`) | [E8DBB67F...](https://testnet.xrpl.org/transactions/E8DBB67FDC665262FF11196A3A22A9681253C91F690615340E143DE5162378C0) |
| 5 | `"Flags": 0` -> still `tfFullyCanonicalSig` | [141CC815...](https://testnet.xrpl.org/transactions/141CC815287A4B1B50A6D779C9A1C6DE5F85B9B99CB2852AD79C8F320DCCF43F) |
| 6 | `Account` == this key | firmware `DataError` (no submit) |
| 7 | Cancel co-sign warning | `Action was cancelled` |
| 8 | Master replace list (quorum 3->4) | [49D9C7C6...](https://testnet.xrpl.org/transactions/49D9C7C653C06AFBEBD7B648D495A1A956FE0E6B7AA63610C668253249688369) |
| 9 | Member replace list (quorum 4->3) | [1AE835B3...](https://testnet.xrpl.org/transactions/1AE835B3B4A456CDA51E3F578D96E5AFBC914B1598CD3489E777D0A9B787FF48) |
| 10 | Master delete list | [05F77441...](https://testnet.xrpl.org/transactions/05F77441354A928051F8FF7254AC3357DC4309D29C41DB338500DF0A1AF27197) |
| 12 | Member delete list | [254C0C92...](https://testnet.xrpl.org/transactions/254C0C92CC18130C411D812CB3172B558631AF07F3DEEFEC9DF6A5D7CE6EAA88) |


## License

Scripts and recordings are for demonstrating unsigned firmware. XRPL testnet only.
