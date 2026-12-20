# Changelog

Todas as mudanças relevantes do **Study Notes (Caderno de Estudos)** são documentadas neste arquivo.

---

## [1.6.1] — 2026-12-20

### Adicionado
- **Edição inline direta nas caixas de texto dentro do "Inserir desenho" (`DrawingPad`)**:
  - Ao adicionar uma caixa de texto (botão no cabeçalho ou atalho `X` no Desktop), o cursor já abre **diretamente dentro da caixa sobre a lousa** com `TextField` multilinha, sem abrir modal (*Dialog*/*BottomSheet*), tanto no Android quanto no Desktop.
  - Em caixas existentes, o 1º toque seleciona imediatamente (sem atraso) e tocar novamente — ou acionar o ícone de lápis — abre a edição inline.
  - Toda a formatação fica na **barra flutuante da caixa**: alça de arraste durante a edição, **Concluir**, **A- / A+**, **Negrito**, **Itálico**, **Cor do texto**, **Fundo da caixa** (Transparente, Claro, Creme ou Escuro), **Duplicar** e **Excluir**.
  - Atalhos de tecla única (`P/T/L/M/G/E/S/R/X`, `[`/`]`, `Delete`/`Backspace`, `Ctrl/Cmd+Z/Y/D`) ficam pausados enquanto você digita (`Esc` conclui a edição), e caixas deixadas vazias são descartadas automaticamente ao concluir ou tocar fora.
- **Toque em área vazia abre o teclado e posiciona na última linha (Android/iOS e Desktop)**:
  - Tocar ou clicar em qualquer espaço vazio abaixo do conteúdo (considerando o zoom real do `InteractiveViewer`) posiciona o cursor no **final da última linha editável** — criando um parágrafo ao final caso o último bloco não seja texto (como um bloco de código).
  - Suporte a `forceShow` no serviço IME do `AppFlowyEditor` vendored para garantir que o teclado virtual sempre abra/reabra no Android e iOS, mesmo após recolher o teclado e tocar novamente na folha.
- **Testes automatizados**: `test/v160_drawing_textbox_test.dart` atualizado para o fluxo inline (Desktop e Mobile `360×740`) e novo `test/v160_polish_test.dart` cobrindo alinhamento do bloco de código (`32 px` e `24 px`) e toque em área vazia no Android e Desktop.

### Corrigido
- **Alinhamento do bloco de código no papel pautado/quadriculado/pontilhado**:
  - Altura de layout travada em múltiplo inteiro exato de `lineSpacing` via `_SnapHeightToStep` (`RenderProxyBox` com `hitTestChildren` sincronizado) e `zeroPadConfig` no `CodeBlockComponentBuilder`, mantendo o texto abaixo perfeitamente alinhado em qualquer quantidade de linhas.

---

## [1.6.0] — 2026-12-20

### Adicionado
- **Caixas de texto dentro do "Inserir desenho" (`DrawingPad`)**:
  - Botão **Adicionar caixa de texto** no cabeçalho (Desktop e Android) e atalho `X` no Desktop para inserir quantas caixas de texto quiser sobre o desenho.
  - Editor responsivo (*Dialog* no Desktop / *BottomSheet* no Android) com texto multilinha, tamanho da fonte (`12–72 px`), **Negrito**, **Itálico**, paleta de cores e **fundo da caixa** (Transparente, Claro, Creme ou Escuro).
  - Manipulação direta na lousa: arrastar para qualquer posição, redimensionar largura pela alça lateral (`44×44` no mobile), duplo toque para editar e barrinha flutuante rápida (**Editar, A-, A+, Negrito, Duplicar, Excluir**), além de `Delete`/`Backspace`, `Ctrl/Cmd + D` e `Esc` no Desktop.
  - Renderização unificada via `InkPagePainter.paintTextBox` nas caixas flutuantes da folha, no bloco legado, nas miniaturas e na exportação PDF/Markdown.
  - Textos das caixas indexados no campo `plainText` para aparecerem na **busca global (FTS5)** e na **pesquisa de folha**.
- **`DrawingPad` ("Inserir desenho") unificado com o modo Desenhar sobre a folha**:
  - Passa a usar `PageInkController`, `PageInkLayer` e `InkFloatingToolbar` com todas as **9 ferramentas**: Caneta esferográfica, Caneta tinteiro, Lápis, Marca-texto, Balde vetorial, Borracha de traço, Borracha de precisão, Selecionar/mover e Régua (com *snap* de 45° e ângulo).
  - Sliders contínuos de **espessura** (`1.5–28 px`) e **opacidade** (`12%–100%`), **Estabilizador de traço** (`Desligado`, `Suave`, `Forte`), **Formas inteligentes (`QuickShape`)**, paleta completa e atalhos de teclado no Desktop (`P/T/L/M/G/E/S/R`, `[`/`]`, `Ctrl+Z/Y/D`, `Delete`, `Esc`).
  - No **Android / Mobile**: barra inferior alcançável pelo polegar com *BottomSheet* completo, *Desenhar com o dedo* e gestos de 2 dedos (Desfazer) / 3 dedos (Refazer).
- **Seletor de papel e cor de fundo livre no "Inserir desenho"**:
  - Novo painel responsivo (*BottomSheet* no mobile / *Dialog* no desktop) com 4 estilos de papel (**Em branco**, **Pautado**, **Quadriculado**, **Pontilhado**), **10 cores pré-programadas**, seletor livre **HSV** (Saturação × Brilho + Matiz) e campo **HEX (`#RRGGBB`)** sincronizados ao vivo.
  - Persistência retrocompatível em `FloatingDrawingItem` (`bgColor`) e suporte no bloco legado (`drawing`), com contraste automático das pautas/grade/pontos e propagação para caixas na nota, miniaturas e exportação PDF/Markdown.
- **Mesa livre para desenhos (mesmo fora da folha)**:
  - `FloatingDrawingLayer` desacoplada do recorte (`Clip.antiAlias`) da folha em um palco expandido ao redor das folhas (`_deskMarginX`, `_deskMarginTop`, `_deskMarginBottom`), permitindo posicionar, clicar, arrastar, redimensionar e editar desenhos em qualquer lugar (incluindo coordenadas negativas à esquerda/acima e além da borda direita/inferior) nos modos *Individual*, *Uma embaixo da outra* e *Lado a lado*.
- **Novos testes automatizados** (`test/v150_drawing_and_zoom_test.dart` e `test/v160_drawing_textbox_test.dart`): cobrem as ferramentas unificadas no Desktop e Mobile, mudança de cor de fundo por preset e HEX, caixas de texto (criar/editar/formatar/mover/redimensionar/duplicar/excluir/FTS5/exportação), persistência SQLite fora da folha, arraste para coordenadas negativas e zoom mínimo de **20%**.

### Corrigido
- **Limite mínimo de zoom corrigido para 20% (antes travava em 85%)**:
  - Corrigido o cálculo de escala 2D (`_scale2D` + `scaleByDouble(s, s, s, 1.0)`) em `NoteEditorPane`, `DrawingPad` e `FloatingDrawingLayer` — anteriormente o eixo Z permanecia em `1.0`, fazendo `Matrix4.getMaxScaleOnAxis()` retornar no mínimo `1.0` abaixo de 100% e travar o botão `-` em `85%`.
  - Atualizado `boundaryMargin` para `EdgeInsets.all(double.infinity)` nos dois `InteractiveViewer`s e ajustado `_ZoomPill` para desabilitar `-` apenas em `<= 20%` e `+` apenas em `>= 400%`.
- Corrigido overflow horizontal no *BottomSheet* de pincéis em telas compactas (`360×740`) posicionando o rótulo **Estabilizador** acima do `SegmentedButton`.
- Corrigido envio de coordenadas de arraste/redimensionamento e proteção contra zoom/pan acidental com mouse ou palma + stylus no `DrawingPad`.

---

## [1.4.0] — 2026-12-19

### Adicionado
- **Caixas de desenho livres (`FloatingDrawingLayer`)** fora do fluxo de texto (nunca desalinhando as linhas pautadas), com barra superior enxuta (**arrastar, Editar, Travar, Excluir**), redimensionamento vetorial pelos 4 cantos, persistência no SQLite, miniaturas e exportação PDF/Markdown. Blocos legados travam a altura em múltiplo exato de `lineSpacing` e oferecem a opção **Soltar na folha (mover/redimensionar)**.
- **Código inline persistente** até desativação manual (`_stickyStyles` no `AppFlowyEditor` vendored).
- **Pesquisar folha dentro da nota** (botão de lupa no controlador de folhas e `Ctrl/Cmd + G` no desktop), com salto por número ou busca por texto/legendas ignorando acentos.
- **Zoom no `DrawingPad`** com pinça de 2 dedos e pílula compacta de controle.
- **Testes automatizados** (`test/v140_features_test.dart`).

### Corrigido
- Corrigidos zoom e foco ao criar/duplicar folhas nos modos *Uma embaixo da outra* e *Lado a lado*.
- Removido botão duplicado de **Papel e fundo** da barra inferior mobile e ocultados atalhos de teclado de PC em telas compactas.
- Corrigidos commits de arraste/redimensionamento/rotação rápidos em `FloatingDrawingLayer` e `FloatingImageLayer`, hit-test da alça de imagem e proteção contra zoom acidental com palma + stylus.

---

## [1.3.0] — 2026-12-14

### Adicionado
- Orientação de folha **Retrato / Paisagem** (com serialização e exportação PDF).
- Reconhecimento de **triângulo** no `QuickShape` (além de reta, círculo e retângulo).
- Melhorias no **código inline**, bloco de código no mobile e HUD sem sobreposição em telas compactas (`360×740`).
- Testes automatizados (`test/v130_improvements_test.dart`).

---

## [1.2.1] — 2026-12-13

### Corrigido
- Overflows de UI, limpeza de mídias órfãs e ajustes nos testes do CI.
- Workflow Android atualizado com Java 21 e `compileSdk` compatível com plugins antigos.
- Inclusão das DLLs do Visual C++ no instalador Windows.

---

## [1.2.0] — 2026-12-13

### Adicionado
- **Múltiplas folhas** por nota com visualização *Individual*, *Uma embaixo da outra* e *Lado a lado*.
- **Página inicial de matérias com capas** automáticas (miniatura da 1ª nota) ou personalizadas (desenho/imagem).
- **Central visual da matéria**, aba **Tutorial** e atalho global de atalhos (`Ctrl/Cmd + ;`).
- Workflow do GitHub Actions para build automático de APK/AAB Android e publicação em Releases.
