# Dictare pentru iPhone

Aplicație nativă (SwiftUI, iOS 17 sau mai nou). Butonul „Dictează” pornește direct microfonul, iar recunoașterea în română se face pe telefon, cu modelul Parakeet Ultra. Nu folosește dictarea tastaturii și nici recunoașterea vocală Apple.

- La prima pornire se descarcă modelul, circa 650 MB. După aceea aplicația merge fără internet.
- Raportul trece prin ciornă, verificare și publicare. O versiune publicată nu se modifică; corectura devine versiune nouă.
- „Publicat” înseamnă salvat definitiv în baza de date de pe telefon. Nimic nu este trimis în altă parte.

`Dictare/Resurse/text.js` conține regulile de text și este același fișier ca în varianta de calculator. După ce adaugi sau scoți fișiere, rulează `ruby proiect.rb`.

Fluxul GitHub Actions „iOS” compilează aplicația, rulează testele și dictează o înregistrare sintetică prin modelul adevărat.
