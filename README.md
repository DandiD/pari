# Pari

Dividi le spese con gli amici. Niente account, niente limiti di spese al giorno.

- **Pagina**: un solo file, `index.html`, pubblicato su GitHub Pages.
- **Dati**: Supabase. La home mostra tutti i gruppi. Ogni gruppo ha un id che sta nel link (`…/#id`); quelli senza password si aprono dalla home o dal link, quelli con password mostrano solo il nome finché non la inserisci. Le tabelle non sono leggibili direttamente: tutto passa da funzioni `pari_*`.

```
index.html                                  l'app
config.js                                   URL e publishable key di Supabase
privacy.html                                informativa privacy (linkata in fondo all'app)
fonts/, vendor/                             font, supabase-js e avatar Avataaars (DiceBear) serviti dal sito, senza CDN esterni
img/, manifest.webmanifest                   logo (pari-logo.png), icone dell'app e anteprima per la condivisione (og.png)
sw.js                                       service worker: app installabile e apribile anche offline
sitemap.xml, llms.txt                       per Google e per le AI
supabase/migrations/20261018000000_pari.sql schema, regole di accesso, funzioni
supabase/migrations/20261019000000_password.sql password facoltativa e amministratore del gruppo
supabase/migrations/20261020000000_author.sql   solo chi inserisce una spesa può modificarla
supabase/migrations/20261020010000_public_list.sql elenco pubblico dei gruppi per la home
supabase/migrations/20261020020000_admin_link.sql  link da amministratore
supabase/migrations/20261025000000_member_count.sql numero di partecipanti visibile anche per i gruppi privati
supabase/migrations/20261126000000_received.sql   quote ricevute nella scheda di ogni spesa
supabase/migrations/20261126010000_pay.sql        metodi di pagamento preferiti di ogni membro
supabase/migrations/20261205000000_currency.sql   valuta del gruppo (euro, won, yen…)
supabase/migrations/20261211000000_avatar.sql     avatar del profilo: ognuno cambia solo il suo
supabase/migrations/20261211010000_push.sql       iscrizioni alle notifiche push
supabase/migrations/20261211020000_revolut.sql    Revolut tra i metodi di pagamento
supabase/functions/pari-fx/index.ts         cambio Mastercard/Visa per i gruppi in valuta estera
supabase/functions/pari-push/index.ts       notifiche push quando qualcuno aggiunge una spesa
supabase/zanego.local.sql                   ricrea "Zanego ott 26" (NON va su GitHub)
```

---

## 1. Apri il progetto

Apri la cartella in VS Code. Accetta le estensioni consigliate: **Live Server** (per provare in locale) e **Supabase** (facoltativa).

## 2. Prepara il database su Supabase

Dalla dashboard del progetto `lsrqfkracjfwydzgttje`:

1. **SQL Editor → New query**. Incolla tutto `supabase/migrations/20261018000000_pari.sql` e premi **Run**.
   Il file si può rieseguire senza danni.
2. Nuova query: incolla `supabase/zanego.local.sql` e premi **Run**. Ricrea il gruppo "Zanego ott 26" con Daniele, Diego, Pietro, Mirko e Giovanni.
3. **Advisors → Security Advisor**: non dovrebbero comparire avvisi su RLS. Le tabelle hanno RLS attiva e nessuna policy, quindi è voluto.

In alternativa, con la [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started):

```bash
supabase login
supabase link --project-ref lsrqfkracjfwydzgttje
supabase db push
```

Il file `zanego.local.sql` va comunque eseguito a mano nel SQL Editor.

## 3. Inserisci la chiave

**Project Settings → API Keys**: copia la **Publishable key** (`sb_publishable_…`), oppure la legacy **anon key** (`eyJ…`). Incollala in `config.js` al posto di `INCOLLA_QUI_LA_PUBLISHABLE_KEY`.

La publishable key è fatta per stare in una pagina pubblica: si può committare.
**Non usare mai la secret key o la service_role key.**

## 4. Prova in locale

Clic destro su `index.html` → **Open with Live Server**. Poi apri il gruppo (l'id di Zanego è in `zanego.local.sql`):

```
http://127.0.0.1:5500/#<id-del-gruppo>
```

Senza chiave valida, la pagina parte in modalità anteprima con un gruppo di esempio e un avviso in alto.

## 5. Pubblica su GitHub

1. In VS Code: **Source Control → Publish to GitHub** e scegli **repository pubblico**. GitHub Pages è gratuito solo sui repository pubblici. Nel repository non ci sono segreti: `zanego.local.sql` è escluso da `.gitignore`.
2. Su github.com, nel repository: **Settings → Pages → Build and deployment → Source: Deploy from a branch**, branch `main`, cartella `/ (root)`, **Save**.
3. Dopo circa un minuto la pagina è online su `https://dandid.github.io/pari/`.

Il link da mandare agli amici:

```
https://dandid.github.io/pari/#<id-del-gruppo>
```

Dentro l'app, il pulsante **Invita** prepara il messaggio con il link giusto.

Per gli aggiornamenti successivi basta un commit e un push su `main`: Pages si ripubblica da solo.

---

## Gruppi in valuta estera

Un gruppo in won (o in un'altra valuta diversa dall'euro) registra le spese nella sua valuta, ma saldi e pagamenti di chiusura sono in euro. Ogni spesa porta anche quanto è costata in euro a chi l'ha pagata:

- **Addebito della banca**, se chi ha pagato lo scrive nella spesa: è il valore esatto e vale su tutto.
- Altrimenti **stima con il cambio del circuito** usato per quella spesa ("Pagato con": Mastercard, Visa, altra carta, contanti), più l'eventuale commissione della banca di chi ha pagato. Se non si sceglie, vale la carta abituale indicata da ognuno con "Con che carta paghi?".
- Per le spese **in contanti**, se il circuito non risponde o se la carta è un'altra: **cambio BCE** del giorno (api.frankfurter.dev, chiamata direttamente dal browser).

Il cambio dei circuiti passa dalla funzione `supabase/functions/pari-fx`. Legge gli stessi dati dei calcolatori pubblici di Mastercard e Visa, che non sono API documentate: può smettere di funzionare senza preavviso, e in quel caso Pari torna al cambio BCE da solo. Per attivarla:

1. Supabase → **Edge Functions** → nuova funzione con l'editor, nome `pari-fx`.
2. Incolla `supabase/functions/pari-fx/index.ts` e pubblica.
3. Nelle impostazioni della funzione **disattiva la verifica JWT** (la chiave pubblicabile non è un JWT). Con la CLI: `supabase functions deploy pari-fx --no-verify-jwt`.
4. Prova: `https://<progetto>.supabase.co/functions/v1/pari-fx?src=mc&from=KRW&to=EUR&date=2026-12-04` deve rispondere `{"rate":…,"src":"mc",…}`. Un 502 vuol dire che il circuito ha rifiutato la richiesta: i log della funzione dicono perché.

## Notifiche push

Ognuno le attiva dal suo profilo nel gruppo (**Avvisami delle spese**, sotto il saldo), su ogni dispositivo. Quando qualcuno aggiunge una spesa arriva un avviso a chi l'ha pagata e a chi la divide, con la sua parte; chi l'ha inserita non riceve niente. I pagamenti di chiusura e le modifiche alle spese non mandano avvisi. Su iPhone e iPad funzionano solo nell'app installata sulla schermata Home (iOS 16.4 o successivo).

La pagina, dopo aver salvato una spesa nuova, chiama la funzione `pari-push`. La funzione rilegge la spesa dal database e la notifica solo se è stata creata negli ultimi 10 minuti, una volta sola: chi chiama la funzione non può inventare avvisi né ripeterli. Per attivarla:

1. Esegui `supabase/migrations/20261211010000_push.sql` nel SQL Editor (o `supabase db push`).
2. Genera le chiavi VAPID sul tuo computer: `npx web-push generate-vapid-keys`.
3. Supabase → **Edge Functions → Secrets**: aggiungi `VAPID_PUBLIC_KEY` e `VAPID_PRIVATE_KEY` con le due chiavi, e `VAPID_SUBJECT` con `mailto:` seguito dalla tua email. La chiave privata resta solo lì: non va nel repository.
4. Nuova funzione `pari-push`: incolla `supabase/functions/pari-push/index.ts`, pubblica e **disattiva la verifica JWT**. Con la CLI: `supabase functions deploy pari-push --no-verify-jwt`.
5. Prova: `https://<progetto>.supabase.co/functions/v1/pari-push` deve rispondere `{"publicKey":"…"}`. Un 503 vuol dire che mancano i segreti.

Finché la funzione non risponde, il pulsante nell'app dice che le notifiche non sono ancora attive. Se cambi le chiavi VAPID, le iscrizioni vecchie smettono di funzionare: ognuno deve riattivarle.

## Da sapere

- **Pausa per inattività.** Sul piano gratuito Supabase mette in pausa un progetto dopo circa una settimana senza richieste. Si riattiva dalla dashboard con **Restore**, senza perdere dati.
- **Aggiornamenti in tempo reale.** Dopo ogni modifica, la pagina avvisa le altre aperte sullo stesso gruppo tramite Supabase Realtime (broadcast). Se Realtime è spento, la pagina si aggiorna comunque ogni 20 secondi e quando torni sull'app.
- **Tutti i gruppi sono nella home, per chiunque apra Pari.** In cima ci sono quelli già aperti su quel dispositivo ("I tuoi gruppi"), gli altri stanno chiusi in "Altri gruppi su Pari". In un gruppo senza password chiunque entra e può aggiungere spese e modificare nome e partecipanti. Al primo accesso a un gruppo aperto, solo chi l'ha creato riceve l'invito a mettere una password. I gruppi di esempio non compaiono.
- **Ogni spesa la modifica solo chi l'ha inserita.** Non ci sono account, quindi "chi" è il dispositivo: ognuno ha una chiave segreta in `localStorage` e la spesa ricorda l'hash della chiave di chi l'ha creata. Il controllo è nel database, non solo nella pagina. L'amministratore del gruppo può modificare ed eliminare tutte le spese, così niente resta bloccato se qualcuno cambia telefono. Le spese inserite prima di questa regola restano modificabili da tutti. Su iPhone l'app installata e Safari hanno chiavi diverse.
- **Gruppi privati.** Chi crea un gruppo può aggiungere una password (alla creazione o da **Modifica**): nella home se ne vede solo il nome e per entrare serve la password. La password è salvata cifrata (bcrypt); dopo 10 tentativi sbagliati il gruppo si blocca per 15 minuti.
- **Amministratore.** Il dispositivo di chi crea il gruppo riceve una chiave da amministratore (in `localStorage`). Solo con quella si cambia o toglie la password e si elimina il gruppo.
- **Link da amministratore.** Appena creato il gruppo, Pari propone di salvare il link `…/#gruppo&admin=chiave` (si ricopia da **Modifica**). Aperto o incollato su un altro dispositivo, rende amministratori e, nei gruppi privati, fa entrare senza password; la chiave sparisce subito dalla barra degli indirizzi. Se la chiave è persa del tutto, se ne genera una nuova dal SQL Editor (vedi `supabase/migrations/20261020020000_admin_link.sql`) e si apre il link con quella. I gruppi creati prima delle password non hanno amministratore: lo diventa chi imposta la password per primo.
- **La scelta "Tu sei"**, le password già inserite e le chiavi (amministratore, autore delle spese) restano salvate sul dispositivo.
- **Se qualcosa non si carica**, controlla in **Project Settings → Data API** che l'API sia attiva e che lo schema `public` sia esposto. Le funzioni `pari_*` passano da lì.

## App sul telefono

Pari è una PWA: si installa dal browser, senza store.

- **Android (Chrome, Edge, Samsung Internet)**: in alto compare **Installa l'app**, che apre la finestra di installazione del sistema.
- **iPhone e iPad**: lo stesso pulsante spiega come fare da **Condividi → Aggiungi alla schermata Home**. Su iOS l'app installata ha dati separati da Safari, quindi "I tuoi gruppi" parte vuoto: si apre il gruppo incollando il link.
- Una volta installata, il pulsante sparisce.

`sw.js` tiene in cache la pagina, i font, gli script e le icone: l'app si apre anche senza rete, ma i gruppi si caricano solo online. La pagina è sempre scaricata prima dalla rete, quindi un push su `main` arriva subito. Se aggiungi o rinomini file statici, aggiorna la lista `SHELL` in `sw.js` e aumenta `VERSION`.

## Tornare al layout classico

Il layout di prima (schede in alto, bottone "+ Spesa" flottante, scheda spesa con tendine) è salvato nel branch `layout-classico`. Per tornarci:

- **Se il redesign è appena stato unito**: su GitHub apri la pull request del redesign e premi **Revert**, poi unisci la pull request che GitHub crea.
- **In qualunque momento**, dal terminale: `git checkout main && git checkout layout-classico -- index.html && git commit -m "Torna al layout classico" && git push`. Riporta solo `index.html`; il database non cambia, quindi gruppi e spese restano tutti.

## Funzioni del database

| Funzione | Cosa fa |
|---|---|
| `pari_list()` | tutti i gruppi tranne quelli di esempio: id, nome, privato, numero di partecipanti e partecipanti (vuoti per i privati) |
| `pari_get(p_group, p_token)` | gruppo (con `pay`, i metodi di pagamento) e spese (ognuna con `author`, l'hash di chi l'ha inserita); `null` se l'id non esiste, `{"locked": true, "name": …}` se serve la password |
| `pari_unlock(p_group, p_pass)` | prova la password: `{token}` oppure `{error}` (`wrong_password`, `too_many_attempts`) |
| `pari_save_group(p_group, p_name, p_members, p_example, p_token, p_admin)` | crea o aggiorna il gruppo (id di almeno 20 caratteri); alla creazione registra la chiave da amministratore |
| `pari_set_password(p_group, p_token, p_admin, p_new)` | imposta, cambia o toglie (`p_new` vuota) la password; solo l'amministratore; restituisce il nuovo token |
| `pari_save_expense(p_group, p_id, p_body, p_token, p_author, p_admin)` | crea o aggiorna una spesa: importo in centesimi interi, massimo 3000 spese per gruppo; per modificarla serve la chiave di chi l'ha creata o quella da amministratore; quando la modifica, tiene le quote già segnate come ricevute |
| `pari_delete_expense(p_group, p_id, p_token, p_author, p_admin)` | elimina una spesa, con le stesse regole della modifica |
| `pari_mark_received(p_group, p_id, p_member, p_amount, p_token)` | segna la quota di `p_member` come ridata a chi ha pagato la spesa (`p_amount` in centesimi) o la toglie (`p_amount` null); cambia solo `got` nel corpo della spesa. Chi può segnarla (chi ha pagato o l'amministratore) lo decide la pagina |
| `pari_set_pay(p_group, p_member, p_pay, p_token, p_author, p_admin)` | salva (`p_pay` oggetto con `sat`/`satTel`, `pp`/`ppEmail`, `rev`, `iban` + `holder`) o toglie (`p_pay` null) i metodi di pagamento di un membro; li cambia solo il dispositivo che li ha scritti o l'amministratore. Si leggono in `pari_get` (`group.pay`), mai in `pari_list` |
| `pari_claim_admin(p_group, p_admin)` | `{ok: true, token}` se la chiave da amministratore è giusta (token solo per i gruppi privati), altrimenti `{ok: false}` |
| `pari_push_subscribe(p_group, p_member, p_sub, p_token, p_author)` | iscrive il dispositivo alle notifiche del gruppo per `p_member` (`p_sub` è la `PushSubscription` del browser in JSON); se il dispositivo era già iscritto, cambia solo la persona |
| `pari_push_unsubscribe(p_group, p_endpoint)` | toglie l'iscrizione del dispositivo dal gruppo (`p_group` null: da tutti i gruppi) |
| `pari_delete_group(p_group, p_token, p_admin)` | elimina il gruppo e tutte le sue spese; se il gruppo ha un amministratore, serve la sua chiave |

`p_token` serve solo per i gruppi con password: è derivato dalla password e smette di valere quando la password cambia.
