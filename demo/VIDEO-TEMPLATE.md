# Template Rekam Video Demo Sentinel — 90–120 detik (WAJIB < 3 menit)

Format: rekaman layar terminal + explorer, narasi TTS (ElevenLabs Daniel).
Semua nilai alamat/hash diisi dari `docs/deployment.txt` + `docs/loop-evidence.md`
setelah deploy & loop jalan. Jangan rekam sebelum loop live terverifikasi.

## Shot list

### 0:00–0:20 — Masalah (tampilan: README / diagram loop)
Narasi: "A leveraged position can be liquidated in minutes, but the watcher
watching it is usually a server that can die, lag, or be switched off.
Sentinel moves the watcher on-chain: a Reactive contract on Lasna watches a
vault on Base Sepolia and reacts in about one second — no server in between."
Poin visual: teks "watcher = server (fragile)" → "watcher = contract (~1s blocks)".

### 0:20–0:45 — Setup & kontrak (tampilan: docs/deployment.txt)
Tampilkan tiga alamat kontrak ter-deploy:
- MockPriceFeed (Base Sepolia): <ADDR_FEED>
- SentinelVault (Base Sepolia): <ADDR_VAULT>
- SentinelReactive (Lasna): <ADDR_REACTIVE>
Narasi: "These are the live contracts. The vault holds the position, the
price feed reports the market, and the Reactive contract connects them."

### 0:45–1:35 — Loop asli jalan (tampilan: terminal demo + log agen)
Urutan yang harus terlihat, tanpa potongan:
1. `demo/run-demo.sh` menjatuhkan harga lewat MockPriceFeed → event
   AiReviewRequested ter-emit. Tampilkan hash tx origin: <TX_ORIGIN>
2. Agen AI membaca snapshot posisi (entry 3000, trigger 2700, harga jatuh
   −15%) dan mengeluarkan vonis: **Close @84**. Tampilkan baris log vonis.
3. Vonis masuk ke SentinelReactive → callback on-chain ke
   SentinelVault.emergencyClose(). Tampilkan hash tx callback: <TX_CALLBACK>
4. Posisi tertutup di vault — tampilkan status posisi sesudah callback.
Narasi: "The feed drops the price. The AI reviews the position and votes
Close, with 84 percent confidence. The Reactive contract fires the callback,
and the vault closes the position. Origin, verdict, callback — all on-chain."

### 1:35–2:00 — Bukti & tutup (tampilan: rangkuman hash di loop-evidence.md)
Tampilkan rantai bukti lengkap dalam satu layar:
origin tx <TX_ORIGIN> → reactive tx <TX_REACTIVE> → callback tx <TX_CALLBACK>
Narasi: "Every step is verifiable on-chain: the origin event, the reactive
trigger, and the callback that closed the position. Sentinel — an AI-guarded
vault that reacts in about a second. Thank you."

## Checklist sebelum render
- [ ] Loop live selesai minimal 1x CLOSE penuh (bukan simulasi)
- [ ] Tiga hash terisi dari loop-evidence.md dan terbuka di explorer
- [ ] Durasi total ≤ 2:00 (batas aturan 3:00)
- [ ] Alamat kontrak tampil minimal 5 detik di layar
