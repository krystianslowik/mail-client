# Ustawienia i pozostałe ekrany

Status: zaakceptowane. W aplikacji są Ogólne, Czytanie, Skróty i to, co ma w tytule "działa dziś"; reszta czeka na swój etap.

`python3 gen.py && node shoot.js`. Siatka i pasek z `../sidebar` (B+C). Dane zmyślone.
Nazwa pliku: U ustawienia, F pierwsze uruchomienie, R reguły, P pisanie, O odkładanie i wysyłka później,
I skrzynka, M okno 760x520, X najgorszy przypadek. `Dark` to tryb ciemny.

## Zasady

- Ustawienia to ta sama karta, nie osobne okno. Otwiera je zębatka lub ⌘, , zamyka Esc. Panel paska pokazuje sekcje.
- Poniżej 1029 pt panel jest szufladą (`[`), jak w skrzynce. Edytor reguły zajmuje wtedy całą kartę.
- Nagłówek karty 56 pt, kontrolki 28 pt, wiersz ustawienia min. 48 pt, treść do 720 pt, grupa w ramce 12 pt.
- Najwyżej jeden główny przycisk na widoku. Akcje rzadkie i niszczące są zwykłe i otwierają potwierdzenie.
- AI i agent (MCP) są włączane per konto i domyślnie wyłączone. Agent nie ma narzędzia "wyślij".
- Niepewny wynik AI niczego nie przenosi, trafia do "Do przejrzenia".
- Klucz API i tokeny idą do Keychain i nie są pokazywane ponownie.

- Teksty w aplikacji: jedno krótkie zdanie albo nic. Żadnych liczb i uzasadnień, których użytkownik nie potrzebuje.
- Skróty: działają dziś J/K, Enter, Esc, E, V, L, X, O, Z, /, [, ⌘K, ⌘R, ⌘Z. H (etap 6) oraz C, R, A, F, ⌘↩, ⌘⇧↩ (etap 5) jeszcze nie. W aplikacji lista pokazuje tylko działające.

## Rozstrzygnięte

- Maile: domyślnie Auto. HTML zawsze, gdy mail ma formatowanie; zwykły tekst rysowany natywnie.
- Języki: angielski domyślny, kolejny język to jeden plik w `Sources/MailUI/Languages/`. Makiety są po polsku.
- AI: osobno model i effort dla reguł i dla szkiców. Parametrów, których model nie przyjmuje, ekran nie pokazuje.
