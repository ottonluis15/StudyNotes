# Study Notes (Caderno de Estudos)

Aplicativo multiplataforma de anotações de estudo **offline-first**, construído em **Flutter + Dart** com base de código única para **Android, iOS, Windows, macOS e Linux**.

Repositório oficial: [github.com/ottonluis15/StudyNotes](https://github.com/ottonluis15/StudyNotes)

---

## Funcionalidades

### Organização, Página Inicial e Central Visual (v1.2.0)
- **Página Inicial de Matérias com capas**: exibe todas as matérias como cadernos. A **capa padrão** mostra automaticamente a miniatura real da **primeira nota criada** na matéria; no menu `⋮` → **Personalizar capa**, você pode **desenhar a própria capa** (com pincéis, balde e fundo) ou **escolher uma imagem**.
- **Central visual da matéria (galeria)**: ao clicar em uma matéria, abre a grade visual com miniaturas reais da 1ª folha de todas as notas, seleção múltipla (duplicar, mover e enviar para lixeira em lote), botão **Foto** (cria uma nota já com a imagem livre posicionada), busca local, filtros por tag e alternância Grade/Lista.
- **Aba Tutorial**: guia simples e ilustrado dentro do app ensinando matérias, capas, modo caderno, múltiplas folhas, imagens livres, caneta/balde e gestos no Android.
- **CRUD completo & Lixeira com restauração em lote** (`delete_batch_id`), **Tags globais** e **Busca global instantânea (SQLite FTS5)** ignorando acentos (`matematica` encontra `Matemática`), além do **Command Palette (`Ctrl/Cmd + K`)**.

### Editor unificado (Folha de Caderno + Imagens Livres + Desenho)
Tudo funciona em uma **única folha unificada** com largura lógica consistente entre Windows, macOS, Linux, Android e iOS:

- **Múltiplas folhas na mesma nota**: adicione quantas folhas quiser (`+ Nova folha` ou `Ctrl/Cmd + Alt + N`), navegue entre páginas (`< Folha 1 / N >`), escolha ver as folhas **individualmente**, **uma embaixo da outra** ou **lado a lado**, duplique ou exclua folhas — herdando automaticamente o papel/cor da folha atual e exportando cada folha como páginas separadas no PDF.
- **Papel e cor de fundo personalizáveis**:
  - Cores prontas: **Branco papel** (padrão `#FFFFFF`), Creme caderno, Cinza suave, Azul suave, Verde suave, Quadro escuro e **Seguir tema**, com contraste automático do texto e das linhas mesmo quando o app está no modo escuro.
  - Estilos realistas: **Em branco**, **Pautado** (com linha vertical de margem opcional), **Quadriculado** e **Pontilhado**, com espaçamento configurável (`Estreito 24 px`, `Padrão 32 px`, `Largo 40 px`).
  - **Modo caderno no texto**: nos estilos Pautado, Quadriculado e Pontilhado, o texto acompanha as linhas da folha — tanto na quebra automática quanto ao apertar `Enter`, avançando sempre para a linha imediatamente abaixo.
- **Texto rico baseado em blocos**: títulos (H1–H3), negrito, itálico, sublinhado, tachado, listas, checklists, citações, blocos de código com linguagem, divisores e atalhos de teclado/Markdown.
- **Imagens livres na folha (estilo Photoshop / GoodNotes)**:
  - Inserção via galeria, câmera (mobile), arrastar/soltar ou `Ctrl + V` (desktop), com deduplicação local por SHA-256.
  - Arraste livre `(x, y)` sobre toda a folha, redimensionamento proporcional pelos 4 cantos (alvos táteis `44×44 dp` no Android), rotação suave com *snap* a cada 90° + botão rápido **Girar 90°**, controle de camada (*Trazer para frente* / *Enviar para trás*), trava de posição, legenda pesquisável na busca global FTS5 e migração em 1 clique de imagens antigas (*Soltar livre na folha*).
- **Links de vídeo** (YouTube, Vimeo etc.) com player incorporado e marcação de **timestamps**.
- **Camada de escrita à mão e desenho sobre toda a folha (estilo Procreate / Krita enxuto)**:
  - Desenhe, circule e grife diretamente por cima de texto, imagens e espaços livres, com suporte a **mesa digitalizadora** (Wacom, Huion, XP-Pen) e **stylus** (Apple Pencil, S-Pen): pressão, inclinação, rejeição de palma e auto-detecção de caneta mesmo no modo Texto.
  - **4 pincéis**: Caneta esferográfica, Caneta tinteiro (caligráfica), Lápis e Marca-texto (translúcido com `BlendMode.multiply` em folhas claras para não encobrir o texto).
  - **Balde de preenchimento vetorial**: preenche formas fechadas (incluindo formas aninhadas), mantendo o contorno nítido por cima e permitindo recolorir sem duplicar.
  - **Ferramentas extras**: Estabilizador de traço (`Desligado`/`Suave`/`Forte`), **Formas inteligentes (QuickShape)** ao segurar a ponta parada (~450 ms) para retas/círculos/retângulos, **2 borrachas** (por traço inteiro e de precisão com recorte de pontos), seleção/mover/recolorir/duplicar, régua com *snap* de 45°, sliders de espessura e opacidade, e histórico de desfazer/refazer (60 níveis), salvos em formato vetorial binário (`Float32` little-endian).
- **Zoom, centralização e ergonomia Mobile/Android**:
  - Zoom de **25% a 400%** em todos os modos (`Texto`, `Caneta` e `Mover`), botão dedicado para **Centralizar folha**, pinça de 2 dedos, gestos **2 dedos = Desfazer** e **3 dedos = Refazer**, barra inferior alcançável pelo polegar e *bottom sheet* de pincéis e papel.

---

## Atalhos de teclado e gestos

### Navegação geral (Desktop)
| Ação | Atalho |
|---|---|
| **Mostrar todos os atalhos (global)** | `Ctrl / Cmd + ;` |
| Busca rápida (Command Palette) | `Ctrl / Cmd + K` |
| Nova nota na matéria atual | `Ctrl / Cmd + N` |
| Alternar modo foco | `Ctrl / Cmd + \` |
| Abrir guia rápido de atalhos no editor | `Ctrl / Cmd + /` |

### Folha unificada, Múltiplas folhas, Modos e Zoom
| Ação | Atalho |
|---|---|
| **Adicionar nova folha na nota** | `Ctrl / Cmd + Alt + N` |
| **Folha anterior / Próxima folha** | `Alt + PageUp` / `Alt + PageDown` |
| Modo **Texto** | `Alt + 1` |
| Modo **Caneta** (desenhar sobre a folha) | `Alt + 2` |
| Modo **Mover** (imagens livres) | `Alt + 3` |
| Aumentar / Diminuir zoom | `Ctrl / Cmd + +` / `Ctrl / Cmd + -` ou `Ctrl + Scroll` |
| Ajustar folha à tela e centralizar | `Ctrl / Cmd + 0` |
| Centralizar folha mantendo o zoom atual | `Alt + C` |
| Papel e cor de fundo | `Ctrl / Cmd + Shift + P` |
| Rolar horizontalmente na folha ampliada | `Shift + Scroll` |

### Modo Caneta (Desenho)
| Ação | Atalho |
|---|---|
| Caneta esferográfica / Tinteiro / Lápis / Marca-texto | `P` / `T` / `L` / `M` |
| **Balde** (preencher forma fechada) | `G` |
| Alternar **Borracha** (Traço / Precisão) | `E` |
| **Selecionar** e mover traços | `S` |
| **Régua** (segure `Shift` para *snap* de 45°) | `R` |
| Diminuir / Aumentar espessura do pincel | `[` / `]` |
| Duplicar traços selecionados | `Ctrl / Cmd + D` |
| Desfazer / Refazer traço | `Ctrl / Cmd + Z` / `Ctrl / Cmd + Y` (`Ctrl + Shift + Z`) |
| Apagar traços selecionados | `Delete` / `Backspace` |
| Limpar seleção ou voltar ao modo Texto | `Esc` |

### Modo Mover (Imagens livres)
| Ação | Atalho |
|---|---|
| Mover imagem selecionada (`4 px` · com `Shift`: `16 px`) | `↑` `↓` `←` `→` |
| Girar imagem selecionada (`-15°` / `+15°`) | `Q` / `E` ou `[` / `]` |
| Remover imagem selecionada | `Delete` / `Backspace` |
| Desmarcar imagem ou voltar ao modo Texto | `Esc` |

### Editor de texto e Markdown
| Ação | Atalho |
|---|---|
| Negrito / Itálico / Sublinhado / Código inline | `Ctrl / Cmd + B` / `I` / `U` / `E` |
| Títulos H1 / H2 / H3 / Parágrafo normal | `Ctrl / Cmd + Alt + 1` / `2` / `3` / `0` |
| Lista numerada / marcadores / checklist | `Ctrl / Cmd + Shift + 7` / `8` / `9` |
| Marcar item da checklist | `Ctrl + Enter` |
| Citação / Bloco de código / Divisor | `Ctrl / Cmd + Shift + Q` · `Ctrl + Alt + C` · `Ctrl + Shift + H` |
| Colar imagem diretamente na folha | `Ctrl / Cmd + V` |
| Atalhos Markdown | `# `, `- `, `1. `, `[] `, `> `, `` ``` `` |

### Gestos (Android / Tablet / Touch)
- **Pinça com 2 dedos**: aumentar ou diminuir zoom (`25%` a `400%`) em qualquer modo.
- **Toque rápido com 2 dedos** *(modo Caneta)*: desfazer traço.
- **Toque rápido com 3 dedos** *(modo Caneta)*: refazer traço.
- **Segurar ponta parada (~450 ms)** *(modo Caneta)*: ativa **QuickShape** (corrige retas, círculos/elipses e retângulos).

### Portabilidade, Aparência e Sincronização
- **Tema Claro, Escuro e Seguir o Sistema** com persistência local e layout adaptativo (celular, tablet e desktop em 3 painéis + modo foco).
- **Exportação de nota ou matéria inteira** para **PDF** (incluindo capa/sumário, imagens, legendas, desenhos e timestamps) e **Markdown** (`.md` ou `.zip` portátil com `media/`).
- **Backup e restauração em arquivo único (`.studybackup`)** com verificação SHA-256 prévia, resumo do conteúdo e opção de backup preventivo.
- **Sincronização opcional na nuvem (Supabase)** desativada por padrão, com resolução determinística de conflitos (mesclagem automática por bloco, preservação de ambas as versões no mesmo bloco, cópia recuperável em exclusão vs. edição e deduplicação de mídia por SHA-256).

---

## Stack tecnológica

| Camada | Tecnologia |
|---|---|
| Interface & Multiplataforma | Flutter + Dart |
| Gerenciamento de estado | Riverpod |
| Navegação | GoRouter |
| Banco local & Busca | SQLite + Drift + FTS5 |
| Editor de blocos | AppFlowy Editor (vendored em `third_party/`) |
| Desenho & Caneta | `CustomPainter` + `PointerEvent` + `RepaintBoundary` |
| Exportação & Backup | `pdf`, `archive`, `crypto`, `file_picker` |
| Sincronização opcional | API REST Supabase (Auth, PostgREST, Storage + RLS) |

---

## Estrutura do projeto

```text
lib/
├── app/                # Inicialização, rotas, shell responsivo, DI e temas
├── core/               # Breakpoints, utilitários e widgets compartilhados
├── data/
│   ├── local/          # Banco SQLite (Drift), DAOs e tabelas
│   ├── remote/         # Gateway HTTPS REST para Supabase
│   ├── repositories/   # Implementações locais dos repositórios
│   └── sync/           # Motor offline-first, sessões e resolução de conflitos
└── features/           # Módulos por funcionalidade (subjects, notes, editor, tags, search, trash, settings, sync)
supabase/migrations/    # Esquema PostgreSQL + RLS + Storage privado
windows/installer.iss   # Script pronto do Inno Setup para instalador Windows
test/                   # Testes unitários e de widgets
```

---

## Como executar localmente

### Pré-requisitos
- Flutter SDK (`>=3.27.0`) e Dart SDK (`>=3.6.0`).
- Para Windows: Visual Studio 2022 com workload **Desenvolvimento para desktop com C++**.
- Para Android: Android Studio + Android SDK.

### Comandos

```bash
git clone https://github.com/ottonluis15/StudyNotes.git
cd StudyNotes
flutter pub get
dart analyze lib test
flutter test
flutter run -d windows
```

---

## Sincronização opcional na nuvem (Supabase)

O aplicativo funciona 100% offline sem conta. Para ativar a sincronização entre dispositivos:

1. Crie um projeto no [Supabase](https://supabase.com/).
2. No **SQL Editor**, execute o arquivo [`supabase/migrations/001_initial_sync_schema.sql`](supabase/migrations/001_initial_sync_schema.sql).
3. No app, acesse **Configurações → Sincronização na nuvem (Opcional)**, ative o interruptor, informe a **Project URL**, a **Anon Key** e entre ou crie sua conta.

---

## Compilando o APK Android direto no GitHub (sem Android Studio)

O repositório já conta com o workflow [`.github/workflows/android-build.yml`](.github/workflows/android-build.yml) pronto para compilar o app Android na nuvem do GitHub:

### Opção 1 — Compilar manualmente pelo navegador
1. Acesse a aba **Actions** do repositório no GitHub.
2. No menu à esquerda, clique em **Build Android APK**.
3. Clique em **Run workflow** → **Run workflow** (marque opcionalmente gerar `.aab` se quiser subir na Google Play).
4. Ao finalizar (~4–6 min), clique na execução concluída e baixe o arquivo em **Artifacts** (`CadernoDeEstudos-Android-v1.2.0`), contendo:
   - `CadernoDeEstudos-v1.2.0-android-universal.apk` (funciona em qualquer Android)
   - `CadernoDeEstudos-v1.2.0-android-arm64.apk` (mais leve, para celulares modernos 64 bits)

### Opção 2 — Gerar automaticamente na aba Releases (por tag)
```bash
git tag v1.2.0
git push origin v1.2.0
```
O GitHub compila os APKs e o `.aab` automaticamente e anexa tudo na página **Releases** do repositório.

*(Opcional para publicação na Google Play Store: adicione os Secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` e `ANDROID_KEY_PASSWORD` em **Settings → Secrets and variables → Actions**; sem eles, o workflow assina automaticamente para instalação direta no celular.)*

---

## Gerando builds localmente

```bash
# Windows (pasta pronta em build/windows/x64/runner/Release/)
flutter build windows --release
# Depois compile windows/installer.iss no Inno Setup para gerar o instalador .exe em dist/

# Android (APK direto ou App Bundle para Google Play)
flutter build apk --release --split-per-abi
flutter build appbundle --release

# Linux / macOS / iOS (executar no respectivo sistema operacional)
flutter build linux --release
flutter build macos --release
flutter build ipa --release
```
