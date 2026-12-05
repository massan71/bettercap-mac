<p align="center">
  <img src="Resources/AppIcon.png" width="160" alt="Icona di Bettercap per macOS">
</p>

<h1 align="center">Bettercap per macOS</h1>

<p align="center">
  Interfaccia nativa SwiftUI per <a href="https://github.com/bettercap/bettercap">bettercap</a>.
</p>

> **Native SwiftUI macOS front-end for [bettercap](https://github.com/bettercap/bettercap).**
> It drives bettercap through its REST API (`api.rest`): it can start bettercap as root through the standard macOS admin prompt, or attach to an instance you already run.

## Crediti

Questo progetto è solo un'interfaccia grafica: tutto il lavoro di rete lo fa **[bettercap](https://github.com/bettercap/bettercap)**, creato da **Simone Margaritelli ([@evilsocket](https://github.com/evilsocket))** e dai suoi contributori, distribuito con licenza GPL-3.0.
Questo repository non contiene il codice né il binario di bettercap: va installato o compilato a parte seguendo la [documentazione ufficiale](https://www.bettercap.org/).

Non è un progetto ufficiale di bettercap.

## Requisiti

- macOS 14 Sonoma o successivo (testato su Apple Silicon)
- Xcode o Swift 5.10+ per compilare
- un binario di bettercap ([istruzioni](https://www.bettercap.org/project/installation/))

## Installare con Homebrew

```bash
brew install --cask massan71/tap/bettercap-mac
```

Il cask installa anche la formula `bettercap` di Homebrew, che l'app trova da sola in `/opt/homebrew/bin/bettercap`.
L'app non è firmata con un certificato Apple Developer: il cask rimuove l'attributo di quarantena, così si apre senza l'avviso di Gatekeeper.

## Compilare

```bash
git clone https://github.com/massan71/bettercap-mac.git
cd bettercap-mac
./build-app.sh          # aggiungi --zip per creare anche lo zip della release
open build/Bettercap.app
```

In alternativa apri `Package.swift` in Xcode ed esegui lo schema **BettercapMac**. Nessuna dipendenza esterna.

## Due modalità

**Avvia bettercap**: l'app lancia il binario come root tramite la richiesta standard della password amministratore di macOS. L'app cerca bettercap in `../bettercap`, `/opt/homebrew/bin` e `/usr/local/bin`; puoi anche sceglierlo a mano.
L'API REST ascolta solo su `127.0.0.1` con utente e password casuali generati a ogni avvio, scritti in un caplet con permessi 600 in `~/Library/Application Support/BettercapMac/`. L'output del processo è visibile nella Dashboard.
"Ferma bettercap" invia `exit` tramite API; se il processo non termina, l'app chiede di nuovo la password per chiuderlo. Chiudendo l'app, bettercap viene fermato.

**Collegati a un'istanza**: per un bettercap già avviato, ad esempio:

```bash
sudo bettercap -eval "set api.rest.username user; set api.rest.password pass; set api.rest.websocket true; api.rest on"
```

La password viene salvata nel Portachiavi. Da riga di comando:

```bash
build/Bettercap.app/Contents/MacOS/BettercapMac --connect http://user:pass@127.0.0.1:8081
```

## Sezioni

| Sezione | Cosa fa |
| --- | --- |
| Dashboard | Interfaccia, gateway, sessione, pacchetti, grafico dei protocolli, traffico per host, interruttori rapidi, log del processo |
| Host LAN | Tabella ordinabile e filtrabile, dettagli e metadati, alias |
| WiFi | Access point, client e mappa radar (distanza in base al segnale). Serve `wifi.recon` con un'interfaccia in modalità monitor |
| Bluetooth LE | Scansione nativa con CoreBluetooth: nome, produttore, segnale, servizi. Il modulo `ble.recon` di bettercap [non è supportato su macOS](https://www.bettercap.org/modules/ble/), quindi l'app non lo usa |
| Moduli | Avvio e arresto, modifica dei parametri (applica e riavvia), comandi, stato |
| Eventi | Flusso live (websocket o polling), filtri per categoria e testo, JSON completo |
| Sniffer | Pacchetti di `net.sniff` per protocollo, impostazioni (traffico locale, verboso, filtro BPF, salvataggio pcap) |
| Console | Comandi bettercap con cronologia (frecce su e giù) |

## Icona

L'icona è generata da codice: `swift Scripts/make-icon.swift Resources && iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns`.

## Uso responsabile

bettercap è uno strumento per test di sicurezza. Usalo solo su reti e dispositivi tuoi o per cui hai un'autorizzazione esplicita.

## Licenza

GPL-3.0, come bettercap. Vedi [LICENSE](LICENSE).
