# Contribuir com o Organessônium Android

Comece pelo [setup do README](README.md#develop-and-verify-on-android), pelo [mapa de arquitetura](docs/architecture.md) e pelo [contrato de comportamento](docs/behavior_contract.md). Confira `git status` e registre o HEAD como ponto de retorno. Separe as mudanças da tarefa de alterações locais em andamento.

## Adicionar uma tela ou um idioma

1. Coloque a apresentação em `lib/src/ui/<recurso>`. Registre a rota no dono da navegação correspondente. Observe em `AppScope` apenas os aspectos que a tela usa. Mantenha operações de rede e persistência nos serviços e repositórios.
2. Use `AppStrings.of(context)` com chaves ARB e descrições no catálogo inglês. Atualize os catálogos existentes e siga o [guia de idiomas](docs/localization.md) para incluir um novo locale.
3. Monte o widget com os delegates gerados e o locale explícito quando o teste verifica texto ou pixels. Fixe tema, DPR, tamanho e escala de texto antes de comparar uma imagem de referência. Verifique ações e navegação com testes de widget.
4. Para mudanças no armazenamento, use dados sintéticos e o adaptador HTTP dos testes. Cubra o formato em uso, leitura legada, cancelamento e retomada que o código alterado possa afetar. Use o [roteiro de aparelhos](docs/testing_devices.md) para validação física.

## Estilo e revisão

- Use `///` para documentar o contrato das APIs públicas, incluindo entradas, saídas, efeitos e invariantes quando relevantes. Use `//` para explicar uma decisão que o código não torna evidente. O histórico Git registra autoria.
- Preserve identidade visual, esquemas armazenados e APIs compatíveis. Atualize o README ou o guia correspondente quando um contrato mudar. Um ADR curto pode registrar uma decisão com efeitos em mais de um módulo.
- Rode geração, formatação, análise, os testes relacionados e o build pertinente. Ao integrar uma etapa, rode a suíte completa e veja o [checklist de release](docs/release_checklist.md).
- Revise `git diff` antes do commit. Anexe a descrição do cenário, modo de build e resultado. Use a exportação de diagnóstico redigida para investigar falhas. Dados reais, tokens, arquivos de recuperação, chaves de assinatura e dumps do aparelho ficam fora do Git e do CI.
