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

| Moment | Co się rusza | Sprężyna / czas | Przerwanie | RM |
|---|---|---|---|---|
| Archiwizuj (E, przesunięcie) | duch wiersza w prawo i gaśnie | snappy | Z zawraca ducha | zanik 120 ms |
| Odłóż | duch w lewo i gaśnie | snappy | jw. | zanik |
| Przeniesienie do folderu (V) | duch w stronę paska bocznego | snappy | jw. | zanik |
| Luka na liście | wiersze pod spodem dosuwają się | snappy, addytywnie | sumuje się | zanik |
| Cofnij (Z) | wiersz wraca z tej strony, w którą poszedł, lista się rozsuwa | snappy | nowy cel | zanik |
| Podniesienie wiersza myszą (po 10 pt) | duch 1:1 pod kursorem od punktu chwytu, skala 1,03, cień, lekki przechył od ruchu (maks. 4°) | lift; pozycja bez sprężyny | zawsze | bez skali i przechyłu |
| Kilka zaznaczonych | stos do 3 kart z licznikiem | lift | zawsze | stos bez ruchu |
| Cel pod kursorem | wiersz folderu/etykiety podświetlony | natychmiast | - | bez zmian |
| Upuszczenie na folder | duch maleje do ikony folderu i gaśnie | released, z prędkością puszczenia | akcja wykonana przy puszczeniu, Z cofa | zanik |
| Puszczenie obok, Esc | duch wraca na miejsce | released, z prędkością | można złapać w locie | zanik |
| Przesunięcie dwoma palcami | systemowe `NSTableViewRowAction` (idzie za palcem); dodajemy tylko ruch po zadziałaniu | - | system | system |
| Szuflada paska bocznego | wjeżdża z lewej, tło się przyciemnia | panel | [ w trakcie zawraca | zanik |
| ⌘K, pickery | z klawiatury: nic; z myszy: zanik | 100 ms | pole od razu ma fokus | natychmiast |
| Nowa wiadomość | z myszy: rośnie od 0,96 z zanikiem; z klawiatury (C): tylko zanik 100 ms | panel | Esc w trakcie | zanik |
| Wyślij | duch panelu leci w górę i gaśnie | panel | Z: panel wraca | zanik |
| Toast | wysuwa się 12 pt od dołu | snappy | nowy tekst podmienia w miejscu | zanik |

Przeciąganie jako ruchoma kopia w oknie, nie `NSDraggingSession` (system sam rysuje wtedy obraz i powrót).

## Kod

- `Sources/MailUI/Spring.swift`: sprężyna liczona dokładnie (nie zależy od liczby klatek).
- `Sources/MailUI/Motion.swift`: która sprężyna kiedy, RM, przechył, prędkość kursora.
- `Sources/MailApp/MotionDriver.swift`: Core Animation dla "puść i zapomnij", display link dla przeciągania, `MotionGhost`. `MotionSettings.instant` dla zrzutów i pomiarów.

Jeszcze nie podłączone do widoków. Kierunek przechyłu i osi y do sprawdzenia na Macu. Karta wiersza w duchu: `x: 10, y: 0, szerokość - 20, wysokość 80`.

Przy podłączaniu:

- Zanik ducha: `alphaValue` przez `SpringDriver` z `epsilon: SpringState.unit`, usunięcie w `done` niezależnie od wyniku.
- `reloadData()` używa widoków wierszy ponownie: przy kolejnych E czyścić animacje i przypisywać je po kluczu wątku.
- Zmiany z synchronizacji w tle nie używają `MotionSettings.source` (zdarzenie bywa stare), są natychmiastowe.

## Źródła

- emilkowal.ski: [great animations](https://emilkowal.ski/ui/great-animations), [you don't need animations](https://emilkowal.ski/ui/you-dont-need-animations) (poniżej 300 ms, przerywalność, nie animować klawiatury i częstych akcji), [good vs great](https://emilkowal.ski/ui/good-vs-great-animations) (ruch od miejsca, które go wywołało).
- rauno.me, [interaction design](https://rauno.me/craft/interaction-design): ciągłość prędkości, przerywalność, akcje niszczące dopiero po zakończeniu gestu, spójność przestrzenna.
- Apple WWDC23 [Animate with springs](https://developer.apple.com/videos/play/wwdc2023/10158/) i WWDC18 [Designing fluid interfaces](https://developer.apple.com/videos/play/wwdc2018/803/): tłumienie 1 domyślnie, ok. 0,8 po geście z pędem, przekazanie prędkości.
- linear.app, family.co, paco.me: sprawdzone strony nie podają konkretnych reguł ruchu.
