UPPDRAG Codex 2 (barorder / Truckmeet Manager) – A: designsystem och app-skal (P0-08)
Worktree: barorder-c2 (branch c2/p0-designsystem-bar). Repo: barorder (src/admin = Manager, src/components = gamla personalappen).

1. Skapa ett gemensamt designsystem i src/ui/: designtokens (färger, typografi, avstånd, radier, skuggor, mörkt/ljust), komponenter: Button, IconButton, Card, DataTable (sortering, tom/laddar/fel), Form-fält med validering, Select, Modal/Drawer, Tabs, Toast, StatusBadge, ProgressBar, Skeleton, EmptyState, ErrorState, ConnectivityBanner. Tillgänglighet (tangentbord, fokus, ARIA) och mobil-först layout.
2. Appskal: desktop (sidomeny + toppfält med eventväljare, sök, notiser, användarmeny) och mobil (bottennavigering med roll-anpassad startsida). Samma skal för alla moduler; befintliga adminmoduler (sponsorer, funktionärer, biljetter, truckar) ska använda designsystemet i stället för egna stilar. Ta bort duplicerad CSS när sidan migrerats.
3. Förbättra navigationsmodellen: modulgrupper (Planering, Ekonomi, Sponsorer, Funktionärer, Truckar & utställare, Biljetter, Program & artister, Hemsida, Kommunikation, Drift). Moduler utan färdigt flöde visas inte som "Under uppbyggnad" i produktionsbygge; de döljs bakom feature-flagga tills flödet är klart.
4. Vitest-tester för komponenternas beteende, rollbaserad navigering och tomma/felande tillstånd. npm run typecheck, lint, test och build ska vara gröna.
5. docs/DESIGN_SYSTEM.md på svenska: tokens, komponenter, mönster, regler för nya moduler.
Klart när: alla fyra befintliga moduler är migrerade till samma skal och komponenter, bygget grönt, ingen visuell regression i flödena (stickprov med skärmdump av varje modul om verktyg finns).
