# Ruch

Zasady:

1. Model i ramki widoków są od razu w stanie końcowym. Rusza się tylko przesunięcie malejące do zera albo kopia (duch) nad widokami. Żaden klawisz nie czeka na animację.
2. Ruch tylko tam, gdzie coś zmienia miejsce. J/K, przełączanie widoków i zawartość ⌘K: bez animacji.
3. Przytrzymany klawisz (autorepeat) niczego nie animuje.
4. Sprężyny przerywalne: nowy cel zachowuje pozycję i prędkość. Odbicie tylko po geście, który miał prędkość.
5. Nic nie działa w spoczynku: display link istnieje tylko, gdy coś się rusza. Budżet klatki przy 120 Hz: ok. 8 ms, więc na klatkę tylko przesunięcie, skala, przezroczystość.
6. Emil Kowalski radzi nie animować akcji z klawiatury. Kompromis dla E i H: kursor i lista zmieniają się natychmiast, a wiersz odlatuje jako duch, który niczego nie blokuje. Kolejne naciśnięcia nakładają duchy, nie ustawiają ich w kolejce.

## Momenty

Sprężyny (odpowiedź / tłumienie): snappy 0,25 / 1; panel 0,35 / 1; released 0,35 / 0,8; lift 0,2 / 0,8.
RM = Reduce Motion (systemowe).

| Moment | Co się rusza | Sprężyna | Przerwanie | RM |
|---|---|---|---|---|
| Archiwizuj, przywróć | kopia wiersza w prawo i gaśnie, lista się zsuwa | snappy | kolejne E przenosi resztę drogi i prędkość | tylko zanik kopii |
| Odłóż, kosz, spam, folder | jak wyżej, w lewo | snappy | jw. | jw. |
| Cofnij (Z) | wiersz wjeżdża z tej strony, w którą poszedł, lista się rozsuwa | snappy | jw. | natychmiast |
| Przesunięcie dwoma palcami | system idzie za palcem; my tylko domykamy lukę | snappy | jw. | natychmiast |
| Podniesienie wiersza myszą (10 pt) | kopia pod kursorem, skala 1,03, cień, lekki przechył (maks. 4°); źródło przygaszone | lift; pozycja 1:1 | zawsze, Esc | bez skali i przechyłu |
| Kilka zaznaczonych | stos do 3 kart z licznikiem | lift | zawsze | jw. |
| Cel pod kursorem | wiersz paska bocznego podświetlony tylko, gdy upuszczenie coś zmieni | natychmiast | - | bez zmian |
| Upuszczenie na folder, etykietę, Kosz, Spam, Odebrane, Z gwiazdką | kopia maleje do wiersza i gaśnie | released, z prędkością puszczenia | akcja przy puszczeniu, Z cofa | zanik |
| Puszczenie obok, Esc | kopia wraca na miejsce | released | nowe przeciąganie usuwa ją od razu | zanik |
| Szuflada (wąskie okno) | wjeżdża i wyjeżdża z lewej | panel | nowy ruch zaczyna się od początku | zanik |
| Pasek boczny w szerokim oknie | nic | - | - | - |
| ⌘K, pickery | z klawiatury nic; z myszy zanik 100 ms | - | pole od razu ma fokus | natychmiast |
| Nowa wiadomość | z myszy rośnie od 0,96; z klawiatury zanik 100 ms; zamknięcie: opada i gaśnie | panel | - | zanik |
| Wyślij | kopia panelu leci w górę i gaśnie | panel | Z: panel wraca | zanik |
| Odpowiedź w wątku, cytaty, podpowiedzi adresów | nic | - | - | - |
| Toast | wysuwa się 12 pt od dołu i tak samo znika; odliczanie się nie rusza | snappy | - | zanik |

Przeciąganie to kopia w oknie, nie `NSDraggingSession` (system sam rysuje wtedy obraz i powrót).

Czego nie ma: przeciągania, gdy pasek boczny jest schowany lub jest szufladą; przewijania paska podczas przeciągania; łapania kopii w locie.

## Kod

- `Sources/MailUI/Spring.swift`: sprężyna liczona dokładnie (nie zależy od liczby klatek).
- `Sources/MailUI/Motion.swift`: która sprężyna kiedy, RM, przechył, prędkość kursora.
- `Sources/MailUI/Dragging.swift`: co i w którą stronę się ruszyło (`lastMove`), co można upuścić gdzie.
- `Sources/MailApp/MotionDriver.swift`, `ThreadDrag.swift`; zrzuty i pomiary mają `MotionSettings.instant`.

Do sprawdzenia na Macu (nic z tego nie było uruchomione): kierunek przechyłu i osi y, przeciąganie, kopie wierszy nad listą, ruch wierszy tabeli.

## Źródła

- emilkowal.ski: [great animations](https://emilkowal.ski/ui/great-animations), [you don't need animations](https://emilkowal.ski/ui/you-dont-need-animations) (poniżej 300 ms, przerywalność, nie animować klawiatury i częstych akcji), [good vs great](https://emilkowal.ski/ui/good-vs-great-animations) (ruch od miejsca, które go wywołało).
- rauno.me, [interaction design](https://rauno.me/craft/interaction-design): ciągłość prędkości, przerywalność, akcje niszczące dopiero po zakończeniu gestu, spójność przestrzenna.
- Apple WWDC23 [Animate with springs](https://developer.apple.com/videos/play/wwdc2023/10158/) i WWDC18 [Designing fluid interfaces](https://developer.apple.com/videos/play/wwdc2018/803/): tłumienie 1 domyślnie, ok. 0,8 po geście z pędem, przekazanie prędkości.
- linear.app, family.co, paco.me: sprawdzone strony nie podają konkretnych reguł ruchu.
