export type Lang = 'en' | 'lt';

export const pickLang = (): Lang => {
  const saved = localStorage.getItem('vm-lang');
  if (saved === 'en' || saved === 'lt') return saved;
  return (navigator.language || 'en').toLowerCase().startsWith('lt') ? 'lt' : 'en';
};
export const setLang = (l: Lang) => localStorage.setItem('vm-lang', l);

export const welcomeCopy = {
  en: {
    brand: 'VeroMaps',
    nav: { how: 'How it works', features: 'Features', enter: 'Enter map', themeToLight: 'Switch to light mode', themeToDark: 'Switch to dark mode' },
    hero: {
      pill: 'Live 3D globe · real day & night',
      title: 'Every place holds a story you never knew.',
      subtitle: 'Discover forgotten, hidden and little-known places on a living 3D globe. Read their stories, watch the light change with the real sun, and add your own.',
      note: 'Free. No sign-up – pick a nickname and go.',
    },
    cta: { start: 'Start exploring', feed: 'Browse the feed', add: 'Add a photo' },
    preview: {
      label: 'A short look at VeroMaps',
      scenes: [
        { title: 'Scroll the stories', text: 'A feed of places, each with its photo, category and story.' },
        { title: 'Find it on the map', text: 'Every place sits on one living globe, with the ones around it.' },
        { title: 'Watch the light change', text: 'The sun, shadows and night lights follow the real time of day – always live.' },
      ],
    },
    how: {
      title: 'How it works',
      steps: [
        'Open the globe – it shows the real time of day anywhere on Earth.',
        'Tap a photo to read its story and history.',
        'Add your own places, vote and comment.',
      ],
    },
    showcase: {
      title: 'Everything an explorer needs',
      subtitle: 'A living globe, real light, stories and a community – in one app that fits in your pocket.',
      map: { icon: '🌍', title: 'One living globe', text: 'Satellite, vector streets and 3D terrain on one globe, powered by Protomaps. Zoom from space down to a single building.' },
      light: { icon: '☀️', title: 'Real sun, real shadows', text: 'Buildings and landmarks light up with the actual sun and moon – golden hour, night lights and shadows follow the real time of day.' },
      stories: { icon: '📜', title: 'Stories behind places', text: 'Every photo carries its story and history – forgotten places, urban legends, hidden corners.' },
      secret: { icon: '🤫', title: 'Secret spots', text: 'Mark a place as secret and the public sees only an approximate location (~300 m). The exact spot stays yours.' },
      small: [
        { icon: '▦', title: 'Feed & votes', text: 'Hot, new, top and near – browse places and upvote the best.' },
        { icon: '💬', title: 'Comments', text: 'Ask questions, share tips, report anything that doesn’t belong.' },
        { icon: '📲', title: 'Install it', text: 'Add to your home screen – the app shell works offline.' },
      ],
    },
    creators: { title: 'Have a photo? Put it on the globe.', text: 'Add a place with its story in seconds. Your nickname is all we need.' },
    final: { title: 'Your city has stories. Start reading them.' },
    footer: { privacy: 'Privacy Policy', rights: 'All rights reserved.', copyright: '© VeroMaps', language: 'Language' },
    cue: 'A short look at VeroMaps',
  },
  lt: {
    brand: 'VeroMaps',
    nav: { how: 'Kaip tai veikia', features: 'Funkcijos', enter: 'Į žemėlapį', themeToLight: 'Įjungti šviesų režimą', themeToDark: 'Įjungti tamsų režimą' },
    hero: {
      pill: 'Gyvas 3D gaublys · tikra diena ir naktis',
      title: 'Kiekviena vieta slepia istoriją, kurios nežinojai.',
      subtitle: 'Atrask pamirštas, paslėptas ir mažai žinomas vietas gyvame 3D gaublyje. Skaityk jų istorijas, stebėk tikrą Saulės šviesą ir pridėk savas.',
      note: 'Nemokamai. Be registracijos – pasirink slapyvardį ir pirmyn.',
    },
    cta: { start: 'Pradėti tyrinėti', feed: 'Naršyti srautą', add: 'Pridėti nuotrauką' },
    preview: {
      label: 'Trumpai apie VeroMaps',
      scenes: [
        { title: 'Naršyk istorijas', text: 'Vietų srautas: kiekviena su nuotrauka, kategorija ir istorija.' },
        { title: 'Rask žemėlapyje', text: 'Visos vietos viename gyvame gaublyje, kartu su aplinkinėmis.' },
        { title: 'Stebėk šviesą', text: 'Saulė, šešėliai ir nakties žiburiai seka tikrą paros laiką – visada gyvai.' },
      ],
    },
    how: {
      title: 'Kaip tai veikia',
      steps: [
        'Atverk gaublį – jis rodo tikrą paros laiką bet kurioje Žemės vietoje.',
        'Paliesk nuotrauką – perskaityk jos istoriją.',
        'Pridėk savo vietas, balsuok ir komentuok.',
      ],
    },
    showcase: {
      title: 'Viskas, ko reikia tyrinėtojui',
      subtitle: 'Gyvas gaublys, tikra šviesa, istorijos ir bendruomenė – vienoje programėlėje, kuri telpa kišenėje.',
      map: { icon: '🌍', title: 'Vienas gyvas gaublys', text: 'Palydovas, vektorinės gatvės ir 3D reljefas viename gaublyje, paremtame Protomaps. Priartink nuo kosmoso iki vieno pastato.' },
      light: { icon: '☀️', title: 'Tikra Saulė, tikri šešėliai', text: 'Pastatai ir paminklai apšviečiami tikros Saulės ir Mėnulio – auksinė valanda, nakties žiburiai ir šešėliai seka tikrą paros laiką.' },
      stories: { icon: '📜', title: 'Istorijos už vietų', text: 'Kiekviena nuotrauka turi savo istoriją – pamirštos vietos, miesto legendos, paslėpti kampeliai.' },
      secret: { icon: '🤫', title: 'Slaptos vietos', text: 'Pažymėk vietą kaip slaptą – viešai matoma tik apytikslė vieta (~300 m). Tiksli vieta lieka tik tau.' },
      small: [
        { icon: '▦', title: 'Srautas ir balsai', text: 'Karšta, nauja, geriausia ir netoliese – naršyk vietas ir balsuok už geriausias.' },
        { icon: '💬', title: 'Komentarai', text: 'Klausk, dalinkis patarimais, pranešk apie tai, kas čia netinka.' },
        { icon: '📲', title: 'Įsidiek', text: 'Pridėk į pradžios ekraną – programėlės apvalkalas veikia ir be ryšio.' },
      ],
    },
    creators: { title: 'Turi nuotrauką? Uždėk ją ant gaublio.', text: 'Pridėk vietą su jos istorija per kelias sekundes. Reikia tik slapyvardžio.' },
    final: { title: 'Tavo miestas turi istorijų. Pradėk jas skaityti.' },
    footer: { privacy: 'Privatumo politika', rights: 'Visos teisės saugomos.', copyright: '© VeroMaps', language: 'Kalba' },
    cue: 'Trumpai apie VeroMaps',
  },
};

export type PrivacyBlock = { h?: string; p?: string };
export const privacyCopy: Record<Lang, { title: string; updated: string; back: string; blocks: PrivacyBlock[] }> = {
  en: {
    title: 'Privacy Policy',
    updated: 'Last updated: December 7, 2026',
    back: 'Back to the map',
    blocks: [
      { p: 'VeroMaps (“we”, “us”) is a living 3D globe of photos and the stories of places. This policy explains what we collect, why we collect it, and the choices you have. It describes exactly what the app does – nothing more.' },
      { h: 'INFORMATION WE COLLECT' },
      { p: 'Guest account: when you post, vote or comment, we create a guest account on this device – the display name you choose and a random token. On our server the token is stored only as a SHA-256 hash. We do not ask for an email address or a password.' },
      { p: 'Content you create: photos, titles, stories, categories, votes, comments and reports you submit, shown with the name you picked. Map error reports and suggested places are stored on our server with the location you chose, so a moderator can check them.' },
      { p: 'Photo location: if your photo contains GPS coordinates, your browser reads them before upload so the photo lands in the right place. You can move the pin or pick the location yourself. On our server all other metadata (EXIF) is stripped and the image is re-encoded to WebP before storage.' },
      { p: 'Secret spots: if you mark a place as secret, the public sees only an approximate location (shifted by ~150–400 m). The exact coordinates are visible only to you.' },
      { p: 'Location data: your device location is used only when you tap “My location”, sort the feed by “near” or use Directions. We never track you in the background. The map centre is used to show the local time of the place you are looking at.' },
      { p: 'Navigation: routes are calculated by an open-source router (Valhalla, OpenStreetMap data) – ours, or the public FOSSGIS server, which receives only the route’s points (start and end; for long walks and bike tours also stops along the way). While you navigate, your position is also sent to our own GPS server (Traccar), not to Google or any other company. If you share your live location, anyone with the link sees your position and route for up to 2 hours; ending navigation stops sharing at once. While you drive, the OpenStreetMap IDs of the roads ahead on your route are sent to the public Overpass API (run by the OpenStreetMap community) to read speed limit details, such as limits by time of day, season or vehicle weight; nothing else is sent to it.' },
      { p: 'Feed recommendations (“For you”): to choose what you see first, we note which places you like, comment on, share, open or get directions to, and how long a photo stays on your screen in the feed. With an account this is kept on our own recommendation server (Gorse, open source), linked only to your account id; without one it stays on this device. It is never sold or shared, and is used for nothing else.' },
      { p: 'Chat: messages you send in city and topic channels, direct messages and groups are stored on our own chat server (Matrix, Synapse), not with any other company. Channel messages are public; direct messages and groups can be read only by their members. Chat is not end-to-end encrypted, so do not share passwords or other secrets there. Your chat account belongs to your guest account and shows your display name.' },
      { p: 'Search and weather: what you type in the search box is sent to Photon (komoot, OpenStreetMap data) to find towns, streets and addresses, and the centre of the map is sent to Open-Meteo to show the weather there. They receive nothing else from us.' },
      { p: 'Saved places, your private pins and where you parked your car stay only on this device.' },
      { p: 'On this device: your nickname, guest token and preferences live in your browser’s local storage. If no server is reachable, the app runs in offline mode and your photos stay only on this device.' },
      { h: 'COOKIES & TRACKING' },
      { p: 'We set no cookies and run no analytics, ads or trackers.' },
      { h: 'THIRD PARTIES' },
      { p: 'Map imagery is loaded by your browser directly from its providers: Protomaps (base map), Esri ArcGIS (satellite), NASA GIBS (day/night imagery), public elevation tiles (terrain), Photon (search) and Open-Meteo (weather). Like any web request, they see your IP address; we send them nothing else. We do not sell or share your personal information with anyone else.' },
      { h: 'YOUR RIGHTS' },
      { p: 'You can change your display name at any time. To remove a photo or other content you added, use the report button on it – a moderator reviews every report. Clearing this site’s data removes the guest account from this device. You can withdraw location permission at any time in your device settings.' },
      { h: 'CHILDREN' },
      { p: 'VeroMaps is not directed at children under 16, and we do not knowingly collect data from them.' },
      { h: 'CHANGES' },
      { p: 'We may update this policy as the app grows; the date above always shows the current version.' },
      { h: 'CONTACT' },
      { p: 'Questions about this policy? Use the report button in the app – a moderator reads every report.' },
    ],
  },
  lt: {
    title: 'Privatumo politika',
    updated: 'Atnaujinta: 2026 m. gruodžio 7 d.',
    back: 'Atgal į žemėlapį',
    blocks: [
      { p: 'VeroMaps („mes“) – gyvas 3D gaublys su nuotraukomis ir vietų istorijomis. Ši politika paaiškina, ką renkame, kodėl ir kokius pasirinkimus turi. Ji aprašo lygiai tai, ką programėlė daro – nieko daugiau.' },
      { h: 'KOKIĄ INFORMACIJĄ RENKAME' },
      { p: 'Svečio paskyra: kai įkeli nuotrauką, balsuoji ar komentuoji, šiame įrenginyje sukuriama svečio paskyra – tavo pasirinktas vardas ir atsitiktinis žetonas. Serveryje žetonas saugomas tik kaip SHA-256 maiša. El. pašto ar slaptažodžio neprašome.' },
      { p: 'Tavo turinys: nuotraukos, pavadinimai, istorijos, kategorijos, balsai, komentarai ir pranešimai, rodomi su tavo pasirinktu vardu. Pranešimai apie žemėlapio klaidas ir pasiūlytos vietos saugomi mūsų serveryje kartu su tavo pasirinkta vieta, kad juos patikrintų moderatorius.' },
      { p: 'Nuotraukos vieta: jei nuotraukoje yra GPS koordinatės, naršyklė jas perskaito prieš įkėlimą, kad nuotrauka atsirastų teisingoje vietoje. Žymeklį gali pastumti arba vietą pasirinkti pats. Serveryje visi kiti metaduomenys (EXIF) pašalinami, o vaizdas perkodekuojamas į WebP prieš išsaugant.' },
      { h: 'SLAPTOS VIETOS' },
      { p: 'Jei vietą pažymi kaip slaptą, viešai rodoma tik apytikslė vieta (pastumta ~150–400 m). Tikslias koordinates matai tik tu.' },
      { p: 'Vietos duomenys: įrenginio vieta naudojama tik kai paspaudi „Mano vieta“, rūšiuoji srautą „netoliese“ arba naudoji maršrutą (Directions). Fone niekada nesekame. Žemėlapio centras naudojamas rodyti vietos, į kurią žiūri, vietinį laiką.' },
      { p: 'Navigacija: maršrutus skaičiuoja atvirojo kodo maršrutizatorius (Valhalla, OpenStreetMap duomenys) – mūsų arba viešas FOSSGIS serveris, kuris gauna tik maršruto taškus (pradžią ir pabaigą; ilgiems žygiams ir dviračių kelionėms – ir sustojimus pakeliui). Navigacijos metu tavo vieta siunčiama ir į mūsų pačių GPS serverį (Traccar), ne į Google ar kitą įmonę. Jei pasidalini gyva vieta, nuorodą turintys mato tavo vietą ir kelią iki 2 valandų; baigus navigaciją dalinimasis iškart sustoja. Važiuojant automobiliu, priekyje esančių maršruto kelių OpenStreetMap numeriai siunčiami į viešą Overpass API (jį palaiko OpenStreetMap bendruomenė), kad sužinotume greičio ribų detales, pvz. ribas pagal paros laiką, sezoną ar transporto svorį; daugiau jam nieko nesiunčiame.' },
      { p: 'Srauto rekomendacijos („For you“): kad parinktume, ką rodyti pirmiausia, įsimename, kurias vietas pamėgai, komentavai, kuriomis dalijaisi, atidarei ar tiesei maršrutą, ir kiek laiko nuotrauka buvo ekrane sraute. Turint paskyrą tai saugoma mūsų pačių rekomendacijų serveryje (Gorse, atviro kodo), susieta tik su paskyros ID; be paskyros – lieka šiame įrenginyje. Niekam neparduodama ir neperduodama, kitiems tikslams nenaudojama.' },
      { p: 'Pokalbiai: žinutės, kurias rašai miestų ir temų kanaluose, asmeniniuose pokalbiuose ir grupėse, saugomos mūsų pačių pokalbių serveryje (Matrix, Synapse), ne kitoje įmonėje. Kanalų žinutės viešos; asmeninius pokalbius ir grupes skaito tik jų nariai. Pokalbiai nėra šifruojami nuo galo iki galo, todėl nesidalink juose slaptažodžiais ar kitomis paslaptimis. Pokalbių paskyra priklauso tavo svečio paskyrai ir rodo tavo vardą.' },
      { p: 'Paieška ir orai: tai, ką įvedi paieškos lauke, siunčiama į Photon (komoot, OpenStreetMap duomenys), kad rastume miestus, gatves ir adresus, o žemėlapio centras – į Open-Meteo, kad parodytume ten esančius orus. Daugiau jie iš mūsų nieko negauna.' },
      { p: 'Išsaugotos vietos, asmeniniai taškai ir pastatytos mašinos vieta lieka tik šiame įrenginyje.' },
      { p: 'Šiame įrenginyje: slapyvardis, svečio žetonas ir nustatymai saugomi naršyklės vietinėje saugykloje. Jei serveris nepasiekiamas, programėlė veikia offline režimu ir nuotraukos lieka tik šiame įrenginyje.' },
      { h: 'SLAPUKAI IR SEKIMAS' },
      { p: 'Nenaudojame slapukų, analitikos, reklamų ar sekiklių.' },
      { h: 'TREČIOSIOS ŠALYS' },
      { p: 'Žemėlapio vaizdus naršyklė krauna tiesiai iš tiekėjų: Protomaps (bazinis žemėlapis), Esri ArcGIS (palydovas), NASA GIBS (dienos/nakties vaizdai), viešos reljefo plytelės, Photon (paieška) ir Open-Meteo (orai). Kaip ir bet kuri užklausa, jie mato tavo IP adresą; daugiau nieko nesiunčiame. Tavo asmens duomenų neparduodame ir niekam kitam neperduodame.' },
      { h: 'TAVO TEISĖS' },
      { p: 'Rodomą vardą gali pakeisti bet kada. Norėdamas pašalinti savo nuotrauką ar kitą turinį, naudok pranešimo mygtuką – moderatorius peržiūri kiekvieną pranešimą. Išvalius šios svetainės duomenis, svečio paskyra pašalinama iš įrenginio. Vietos leidimą gali atšaukti bet kada įrenginio nustatymuose.' },
      { h: 'VAIKAI' },
      { p: 'VeroMaps neskirta vaikams iki 16 metų ir sąmoningai iš jų duomenų nerenkame.' },
      { h: 'POKYČIAI' },
      { p: 'Politiką galime atnaujinti programėlei augant; viršuje esanti data visada rodo dabartinę versiją.' },
      { h: 'KONTAKTAI' },
      { p: 'Klausimų? Naudok pranešimo mygtuką programėlėje – moderatorius perskaito kiekvieną pranešimą.' },
    ],
  },
};