# Spec

## Cel
Prywatny, natywny klient Gmail dla kilku osób. Trzy rzeczy, których brakuje w Gmailu: foldery i etykiety, reguły z AI, edytor, z którym pracuje agent.

## Model
- **Folder**: gdzie wątek leży po wyjściu z inboxa. Najwyżej jeden. W Gmailu to etykieta; wyłączność pilnuje aplikacja. Konflikt (dwa foldery dodane gdzie indziej) pokazujemy, nie zgadujemy.
- **Etykieta**: czego wątek dotyczy. Dowolnie wiele, np. `engagements-fde/<firma>`. Zagnieżdżanie przez `/`; projekty w firmie później (`engagements-fde/<firma>/<projekt>`).
- **Split**: zapisany widok inboxa, niczego nie przenosi. Wątek trafia do pierwszego pasującego: Śmieci, Newslettery, Powiadomienia, Klienci, Internal, Reszta.
- **Reguła**: kiedy, warunki, akcje. Działa na cały wątek przy nowej wiadomości. Reguły mają kolejność, ręczny ruch wygrywa, zmiany zrobione przez reguły nie wyzwalają reguł.
- **Warunek AI**: tak/nie albo wybór z zamkniętej listy (albo "żaden"). Niepewny wynik nic nie rusza i trafia do przeglądu. Akcję ustala człowiek; AI nie wysyła, nie przekazuje i nie kasuje. Włączane per konto.
- **Automatyzacja**: reguła z wyzwalaczem czasowym ("brak odpowiedzi od 3 dni").
- Zaufanie: test reguły na starej poczcie przed włączeniem, "dlaczego to tu jest", cofnij.

Bez AI: newsletter po `List-Unsubscribe`, firma po domenie, internal gdy wszyscy (też DW) są z własnej domeny. Uwaga na domeny darmowe i na moment, gdy do wątku internal dochodzi ktoś z zewnątrz.

"Śmieci" nigdy nie są kasowane: poza inbox, przegląd raz w tygodniu.

## Czytanie i języki

- Domyślnie Auto: mail z formatowaniem jako HTML, mail bez formatowania jako tekst rysowany natywnie. W razie wątpliwości HTML. Tryb globalny (Auto, HTML, Tekst) w ⌘K, pojedynczą wiadomość można przełączyć pod treścią.
- Interfejs po angielsku, polski do wyboru. Kolejny język: plik w `Sources/MailUI/Languages/` i wpis w `Language`.

## Edytor i MCP
- Lokalny serwer MCP w aplikacji: czytanie wątków, tworzenie i edycja draftów. Nie ma narzędzia "wyślij".
- Draft w lokalnej bazie z numerem wersji, synchronizacja do Gmaila w tle.
- Agent edytuje fragmentami; zmiana na nieaktualnej wersji jest odrzucana; człowiek wygrywa.
- Dostęp MCP per konto, domyślnie wyłączony. Ryzyko: prompt injection z treści maili, zwłaszcza gdy agent ma inne narzędzia.

## Gdzie co działa
Reguły w aplikacji (nadrabiają po wybudzeniu). Proste można później zapisać jako filtry Gmaila (bez AI i czasu, bez edycji w API, dodatkowy scope). Worker (homelab) tylko na snooze i send later, opcjonalny per konto.

## Etapy
1. OAuth, sync, baza, wiele kont, kolejka lokalnych zmian. **(w repo)**
2. Układ B: lista, wątek, skróty, ⌘K, archiwizacja, szukanie. Foldery i etykiety. **(w repo)**
3. Splity i silnik reguł (bez AI), test na sucho.
4. Warunki AI.
5. Edytor, undo send, MCP.
6. Snooze i send later (worker), automatyzacje czasowe.
7. Streszczenia i szkice AI.

Bez edytora (etap 5) klient nie zastąpi Gmaila na co dzień. Jeśli codzienne używanie ma ruszyć wcześniej, etap 5 idzie przed 3.

## Założenia do potwierdzenia
- Agent (MCP) działa tylko lokalnie na tym samym Macu. Dostęp z chmury lub telefonu to inna architektura.
- Listę engagementów wpisujemy ręcznie.
