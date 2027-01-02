# mail-client

## Demo (bez konta Google)

    swift run MailApp --demo

Albo jako aplikacja: `./scripts/bundle.sh && open build/mail-client.app --args --demo`. Zrzuty: `design/app/`.

Interfejs jest po angielsku. Język i sposób otwierania maili zmienia się w ⌘K; `--lang pl` ustawia język na jedno uruchomienie.

## Skróty

J/K lub strzałki, Enter, E archiwizuj, D załatwione, # lub ⌫ do kosza, ! spam, * gwiazdka, U przeczytane/nieprzeczytane, V folder, L etykiety, X zaznacz (też ⌘klik), ⌘A wszystkie na liście, O rozwiń wątek, Z cofnij, / szukaj, ⌘K polecenia, [ pasek boczny, ⌘R odśwież, ⌘, ustawienia, ? ściąga ze skrótami, Esc.

Zamknięcie okna nie kończy aplikacji: synchronizacja, odkładanie i wysyłka później działają dalej. Okno wraca po kliknięciu w Docku albo przez menu Okno (⌘0).

Pisanie: C nowa, R odpowiedz, A wszystkim, F przekaż, ⌘↩ wyślij, Esc zamyka i zostawia szkic. Z w ciągu 10 s cofa wysyłkę. Jeśli zamkniesz aplikację w tym czasie, mail wyjdzie po następnym uruchomieniu.

W Koszu i Spamie E (tam też # i ! odpowiednio) przywraca wątek.

Adresy podpowiadają się z poczty na tym Macu (najpierw ci, do których pisałeś). Pliki i obrazki można przeciągnąć lub wkleić do treści. Linki mailto otwierają okno pisania; żeby działały też z innych programów, wybierz mail-client jako domyślny program pocztowy (Mail > Ustawienia > Ogólne). Podpis można pobrać z Gmaila w Ustawieniach, Pisanie.

Prawy klik na etykiecie w pasku: zmiana w folder, nowa nazwa, usunięcie. Usunięcie zdejmuje etykietę z maili także w Gmailu i nie da się go cofnąć; maile zostają. Folderów IMAP i Exchange apka nie usuwa ani nie przemianowuje, bo trzymają maile.
H odłóż, ⌘⇧↩ wyślij później, S streść wątek, ⌘J napisz z AI.

## Do załatwienia

Lista tego, co wisi, niezależnie od folderu: terminy z maili (polski, niemiecki, angielski, z kwotą), Twój ruch, to, co sam obiecałeś w wysłanym mailu, brak odpowiedzi po 3 dniach roboczych i szkice starsze niż dzień. Na koncie z włączonym AI nowe maile poza newsletterami czyta model (ten sam klucz i limit): mówi, co masz zrobić, do kiedy i za ile. Bez AI decydują słowa kluczowe, lokalnie. Wyłącznik: Ustawienia, AI. Tam też włączysz odpowiedzi pisane z wyprzedzeniem (domyślnie wyłączone): czekają przy mailu na tym Macu, nie powstaje z nich szkic w Gmailu i nic nie wychodzi bez Ciebie. E archiwizuje i zamyka sprawę, D tylko zamyka; wraca, gdy w wątku przyjdzie coś nowego. Archiwizacja w skrzynce zamyka pytanie, ale termin zostaje. Dzień przed terminem i w jego dniu przychodzi powiadomienie, po 9:00. Data jest odczytana z tekstu maila, więc może być zła: sprawdź ją w treści.

## Firmy

Pasek pokazuje firmy, z którymi piszesz, od najnowszej. Strona firmy zbiera ludzi, pliki i wszystkie wątki ze wszystkich folderów. Brief (konto z AI) czyta dwanaście najnowszych wątków i mówi, na czym stoi sprawa i co u kogo wisi. Notatki zostają na tym Macu, model ich nie widzi. G otwiera firmę bieżącego wątku, prawy przycisk przypina ją albo ukrywa.

## Sprzątanie

Zabiera z odebranych wszystko starsze niż tydzień, miesiąc albo trzy, w tle i z cofaniem. Zostają maile z gwiazdką, szkice, sprawy do załatwienia i te, na które czekasz. Niżej lista nadawców, którzy zapychają skrzynkę: jednorazowo albo zawsze (reguła). Automaty mogą też znikać same po wybranej liczbie dni. Nic nie jest usuwane.

Odpowiedź wychodzi z adresu, na który mail przyszedł, jeśli z tego adresu już kiedyś wysyłałeś przez to konto Gmail.

## Szukanie

Operatory jak w Gmailu: `from:` `to:` `cc:` `subject:` `label:` `has:attachment` `filename:` `is:unread|read|starred` `in:inbox|sent|trash|spam|anywhere` `before:` `after:` `older_than:` `newer_than:`, cudzysłowy i `-` do wykluczania. Treść maili starszych niż 90 dni nie jest na tym Macu: wiersz na końcu wyników (albo drugi Enter) pyta Gmaila. Agent nie przeszukuje spamu ani kosza.

## Odłóż i wyślij później

Działa tylko na tym Macu: gdy aplikacja nie działa albo Mac śpi, nic nie wyjdzie i nic nie wróci do czasu wybudzenia. Zaległa wysyłka starsza niż doba nie wychodzi, tylko zgłasza błąd. Gmail nie ma odkładania w API, więc odłożony wątek jest w nim po prostu zarchiwizowany; usunięcie lokalnej bazy gubi terminy.

## AI i agent

Klucz API Anthropic w Ustawieniach > AI i agent (trzymany w Keychain). Każde konto włącza się osobno, domyślnie wyłączone. Treść maili idzie do Anthropic. Modele większe niż Haiku mają włączony automatyczny model zapasowy przy odmowie; Claude Opus 5.6 wymaga 30-dniowej retencji danych po stronie organizacji w Anthropic.

Agent (MCP): przełącznik przy koncie uruchamia serwer na `127.0.0.1:47113`, "Kopiuj komendę" daje gotowe `claude mcp add`. Agent czyta i pisze szkice, nie wysyła i nie usuwa. Treść maili to niezaufane wejście: agent z dodatkowymi narzędziami (sieć, shell) może dać się wmanewrować.

## Prawdziwa poczta (macOS 14+, Swift 6)

Gmail:

1. Google Cloud: nowy projekt, włącz Gmail API.
2. OAuth consent screen: External, scope `gmail.modify`, status **In production** (w trybie Testing refresh token wygasa po 7 dniach). Bez weryfikacji Google pokaże ostrzeżenie; limit 100 użytkowników.
3. Credentials: OAuth client typu **Desktop app**.
4. Zapisz pobrany plik JSON jako `~/.config/mail-client/config.json` (chmod 600) albo wpisz same dwa pola:

       {"client_id": "...", "client_secret": "..."}

5. `./scripts/bundle.sh && open build/mail-client.app`, potem menu mail-client > Dodaj konto. To samo z terminala: `swift run mailctl login`, `swift run mailctl sync`.

Lokalna baza: `~/Library/Application Support/mail-client/mail.db`. Poczta leży tam niezaszyfrowana (polegamy na FileVault). `mailctl logout <email>` usuwa kopię i token.

Konto Google Workspace może wymagać zgody administratora na aplikację.

Przy podpisie ad-hoc macOS pyta o dostęp do Keychain po każdym przebudowaniu. Raz na swoim Macu: `./scripts/signing-setup.sh` (potrzebuje `gh`). Skrypt robi certyfikat self-signed i wpisuje go do sekretów repozytorium; od następnego buildu tożsamość jest stała. Zrób kopię `~/.config/mail-client/signing`.

## Microsoft 365 i Outlook.com

Przez Microsoft Graph, logowanie OAuth z PKCE w przeglądarce, bez client secret. Rejestracja aplikacji (raz):

1. https://entra.microsoft.com, Entra ID > App registrations > **New registration**. Potrzebne jest konto z katalogiem Entra (np. darmowe konto Azure); samo outlook.com może nie wystarczyć.
2. Name: dowolna. Supported account types: **Any Entra ID Tenant + Personal Microsoft accounts** (dla samej jednej firmy: Single tenant).
3. Redirect URI: platforma **Public client/native (mobile & desktop)**, adres dokładnie `http://localhost/callback`. Port jest dowolny (Microsoft go ignoruje dla localhost), ścieżka i słowo `localhost` muszą się zgadzać.
4. API permissions > Add a permission > Microsoft Graph > **Delegated**: `User.Read`, `Mail.ReadWrite`, `Mail.Send`. `offline_access` aplikacja prosi sama. Nic więcej, żadnych uprawnień typu Application i żadnego sekretu.
5. Z Overview skopiuj **Application (client) ID** i dopisz do `~/.config/mail-client/config.json` (chmod 600):

       {"microsoft": {"client_id": "...", "tenant": "common"}}

   Obok pól Google, jeśli je masz: `{"client_id": "...", "client_secret": "...", "microsoft": {...}}`. `tenant`: `common` (domyślnie), `organizations`, `consumers` albo identyfikator katalogu (wymagany przy Single tenant).
6. Menu mail-client > Dodaj konto Microsoft, albo `swift run mailctl login microsoft`.

**Zgoda administratora (konta firmowe i szkolne).** Domyślna polityka Microsoftu ("Let Microsoft manage your consent settings") nie pozwala zwykłemu użytkownikowi zgodzić się na `Mail.ReadWrite` dla obcej aplikacji; to samo dotyczy niezweryfikowanego wydawcy w cudzym katalogu i katalogów z wyłączoną zgodą użytkowników. Wtedy przeglądarka pokaże "Need admin approval" i nie wróci do aplikacji. Administrator zatwierdza raz: Enterprise apps > aplikacja > Permissions > Grant admin consent, albo link `https://login.microsoftonline.com/<tenant>/adminconsent?client_id=<client_id>`. Potem loguj się ponownie. Konta osobiste (outlook.com) zgadzają się same.

Czego tu nie ma: etykiety są tylko na tym Macu (kategorie Outlooka wymagałyby dostępu do ustawień skrzynki), foldery są prawdziwe; zaproszenia z kalendarza nie mają karty; brak podpisu z serwera, zdjęć i workera. Szukanie na serwerze zwraca najwyżej 1000 wyników. Załączniki do 150 MB (limit wysyłki skrzynki bywa mniejszy).

## Konto IMAP

Menu mail-client > Dodaj konto IMAP (albo `swift run mailctl login --imap ja@example.com imap.example.com smtp.example.com`). Tylko TLS lub STARTTLS z weryfikacją certyfikatu; hasło (często "hasło aplikacji") w Keychain. Etykiety kont IMAP zostają na tym Macu, foldery są na serwerze. Nowa poczta jest sprawdzana co minutę (bez IDLE). Konta Microsoft (outlook.com, Office 365) nie przyjmują tu haseł: użyj logowania Exchange.

Testy z Dovecot i Mailpit w Dockerze: `scripts/imap-test.sh` (lokalny Swift) lub `scripts/imap-test.sh --docker`. Bez tego `swift test` je pomija.

## Zdjęcia współpracowników

Tylko konta Google Workspace. Jednorazowo w projekcie Google Cloud: włącz **People API**, a na ekranie zgody dodaj scope `directory.readonly`. Potem w Ustawieniach, Konta, "Zdjęcia współpracowników" > Włącz. To osobna zgoda z osobnym tokenem: odmowa, blokada administratora czy wyłączone API nie ruszają logowania ani poczty, zostają litery. Zdjęcia leżą w `~/Library/Application Support/mail-client/photos` (lista odświeżana co dobę, obrazki ważne 7 dni, do 20 MB na konto). Wyłączenie usuwa token i kopię z Maca; dostęp po stronie Google cofasz w ustawieniach konta Google.

## Ikony nadawców

Dwie litery i kolor liczony z adresu; w widoku wszystkich kont kolor oznacza konto. Zaproszenia z kalendarza mają ikonę kalendarza. Ikony firm (Ustawienia, Czytanie; domyślnie wyłączone) idą przez icons.duckduckgo.com: usługa dostaje samą domenę główną nadawcy, nigdy domenę własnej firmy ani dostawców typu gmail.com.

## Gesty

Przesunięcie wątku dwoma palcami w prawo archiwizuje, w lewo odkłada. Zmiana w Ustawieniach, Czytanie.

## DMG do testów

Buduje go CI (workflow `macos`, artefakt `mail-client-dmg`) albo lokalnie `./scripts/dmg.sh`. Tylko Apple Silicon, podpis self-signed (bez sekretów ad-hoc), bez notaryzacji, więc Gatekeeper zablokuje pobraną aplikację. Po przeciągnięciu do Applications:

```sh
xattr -dr com.apple.quarantine /Applications/mail-client.app
```

Przed logowaniem potrzebny jest `~/.config/mail-client/config.json` (patrz wyżej). Po każdej nowej wersji macOS zapyta o hasło do pęku kluczy, bo podpis się zmienia.

## Worker

Odkładanie i wysyłka później przy wyłączonym Macu. Nie jest wdrożony nigdzie. `worker/Dockerfile`, `worker/k8s.yaml`, konfiguracja przez `mailctl worker-login config.json`, potem adres i sekret w Ustawieniach. Worker trzyma tokeny `gmail.modify`: kto ma ten sekret Kubernetes, ma pełny dostęp do poczty.

## Dzień z Makiem

Nic z poniższego nie było sprawdzone na prawdziwym Macu ani na prawdziwym koncie. CI kompiluje aplikację i robi zrzuty z danymi demo.

1. `swift test`, `./scripts/bundle.sh`, `open build/mail-client.app --args --demo`: klikanie, popover "dlaczego tu jest", pickery ⌘K, H, ⌘⇧↩.
2. Konto testowe (nie główne): logowanie, pierwsza synchronizacja, czas i pamięć na dużej skrzynce.
3. Wysyłka do siebie: nowa, odpowiedź w wątku, przekazanie z załącznikiem, cofnięcie w 10 s, wysyłka później, uśpienie Maca przed terminem.
4. Odłóż na 2 minuty; sprawdź w Gmailu, że wraca do Odebranych jako nieprzeczytane.
5. Załączniki: otwarcie i zapis. Pisanie adresów w polu odbiorców (podpowiedzi).
6. Powiadomienia: czy macOS w ogóle pozwala przy podpisie ad hoc.
7. Keychain: tokeny, klucz API, token MCP; czy pyta po przebudowaniu.
8. AI: reguła z pytaniem, próba na starej poczcie, streszczenie, szkic, limit miesięczny.
9. MCP: komenda z ustawień w Claude Code. Claude Desktop prawdopodobnie potrzebuje mostka stdio (nie sprawdzone).
