# mail-client

## Demo (bez konta Google)

    swift run MailApp --demo

Albo jako aplikacja: `./scripts/bundle.sh && open build/mail-client.app --args --demo`. Zrzuty: `design/app/`.

Interfejs jest po angielsku. Język i sposób otwierania maili zmienia się w ⌘K; `--lang pl` ustawia język na jedno uruchomienie.

## Skróty

J/K lub strzałki, Enter, E archiwizuj, V folder, L etykiety, X zaznacz (też ⌘klik), O rozwiń wątek, Z cofnij, / szukaj, ⌘K polecenia, [ pasek boczny, ⌘R odśwież, ⌘, ustawienia, Esc.

Pisanie: C nowa, R odpowiedz, A wszystkim, F przekaż, ⌘↩ wyślij, Esc zamyka i zostawia szkic. Z w ciągu 10 s cofa wysyłkę. Jeśli zamkniesz aplikację w tym czasie, mail wyjdzie po następnym uruchomieniu.

Etykietę zmieniasz w folder prawym klikiem na pasku bocznym.

## Prawdziwa poczta (macOS 14+, Swift 6)

1. Google Cloud: nowy projekt, włącz Gmail API.
2. OAuth consent screen: External, scope `gmail.modify`, status **In production** (w trybie Testing refresh token wygasa po 7 dniach). Bez weryfikacji Google pokaże ostrzeżenie; limit 100 użytkowników.
3. Credentials: OAuth client typu **Desktop app**.
4. Zapisz `~/.config/mail-client/config.json` (chmod 600):

       {"client_id": "...", "client_secret": "..."}

5. `./scripts/bundle.sh && open build/mail-client.app`, potem menu mail-client > Dodaj konto. To samo z terminala: `swift run mailctl login`, `swift run mailctl sync`.

Lokalna baza: `~/Library/Application Support/mail-client/mail.db`. Poczta leży tam niezaszyfrowana (polegamy na FileVault). `mailctl logout <email>` usuwa kopię i token.

Konto Google Workspace może wymagać zgody administratora na aplikację.

Bez podpisu Developer ID macOS może pytać o dostęp do Keychain po każdym przebudowaniu.
