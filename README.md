# Study Notes (Caderno de Estudos)

Aplicativo multiplataforma de anotações de estudo **offline-first**, construído em **Flutter + Dart** com base de código única para **Android, iOS, Windows, macOS e Linux**.

Repositório oficial: [github.com/ottonluis15/StudyNotes](https://github.com/ottonluis15/StudyNotes)

---

## Funcionalidades

### Organização
- **Matérias > Notas** com cor, ícone personalizado, ordenação, arquivamento e contagem automática de notas.
- **CRUD completo** de matérias e notas (criar, renomear, fixar, duplicar, mover entre matérias inclusive arrastando no desktop).
- **Lixeira com restauração em lote** (`delete_batch_id`), restaurando matérias com exatamente as notas excluídas junto delas.
- **Tags globais** com cor, múltiplas tags por nota e filtros combináveis.
- **Busca global instantânea (SQLite FTS5)** por título, conteúdo e tags, ignorando acentos (`matematica` encontra `Matemática`), além de **Command Palette (`Ctrl/Cmd + K`)** no desktop.

### Editor multimodal
- **Texto rico baseado em blocos**: títulos (H1–H3), negrito, itálico, sublinhado, tachado, listas, checklists, citações, blocos de código com linguagem, divisores e atalhos de teclado/Markdown.
- **Imagens offline** (galeria, câmera no mobile, arrastar e colar no desktop) com redimensionamento, alinhamento, legendas e deduplicação local por SHA-256.
- **Links de vídeo** (YouTube, Vimeo etc.) com player incorporado e marcação de **timestamps**.
- **Escrita à mão e desenho** dentro da nota com suporte a **mesa digitalizadora** (Wacom, Huion, XP-Pen) e **stylus** (Apple Pencil, S-Pen): pressão, inclinação, rejeição de palma, folha lisa/pautada/quadriculada/pontilhada, caneta, marca-texto, borracha, seleção, régua, paleta, espessuras e desfazer/refazer, salvos em formato vetorial binário (`Float32` little-endian).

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

## Gerando builds de produção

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
