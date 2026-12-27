# mail-client

## Uruchomienie etapu 1 (macOS 14+, Swift 6)

1. Google Cloud: nowy projekt, włącz Gmail API.
2. OAuth consent screen: External, scope `gmail.modify`, status **In production** (w trybie Testing refresh token wygasa po 7 dniach). Bez weryfikacji Google pokaże ostrzeżenie; limit 100 użytkowników.
3. Credentials: OAuth client typu **Desktop app**.
4. Zapisz `~/.config/mail-client/config.json` (chmod 600):

       {"client_id": "...", "client_secret": "..."}

5. `swift run mailctl login`, potem `swift run mailctl sync`, `swift run mailctl inbox`, `swift run mailctl search zielinska`.

Lokalna baza: `~/Library/Application Support/mail-client/mail.db`. Poczta leży tam niezaszyfrowana (polegamy na FileVault). `mailctl logout <email>` usuwa kopię i token.

Konto Google Workspace może wymagać zgody administratora na aplikację.

Bez podpisu Developer ID macOS może pytać o dostęp do Keychain po każdym przebudowaniu.
