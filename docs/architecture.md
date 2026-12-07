# Arquitetura do Organessônium

[Responsabilidades](#responsabilidades) · [Carregamento](#carregamento-da-biblioteca) · [Rede e persistência](#rede-e-persistência) · [ADR](#adr-de-classificação-e-totais) · [Acoplamentos](#acoplamentos-remanescentes)

## Responsabilidades

As setas indicam dependências de código.

```mermaid
flowchart LR
    App["main.dart / app.dart"] --> UI["Shell e telas"]
    App --> State["AppState"]
    App --> L10n["AppLocalizations"]
    UI --> Scope["AppScope / InheritedModel"]
    UI --> L10n
    Scope --> State
    UI --> Library["Domínio de biblioteca"]
    State --> Library
    State --> Index["SerialIndexService"]
    State --> Discord["DiscordRestStorageService"]
    State --> Local["Repositórios locais"]
    State --> Budget["ResourceBudgetController"]
    Index --> Library
    Index --> Local
    Library --> Models["Modelos de arquivo e serial"]
    Discord --> Crypto["Codecs e chaves"]
    Discord --> API["Discord REST e CDN"]
    Local --> Crypto
```

| Área | Responsabilidade atual |
| --- | --- |
| `main.dart`, `app.dart` | Inicialização, captura de erros, tema, locale do `MaterialApp`, rotas e abertura. |
| `state/app_scope.dart` | Expõe a fachada e publica observações por responsabilidade. A UI recebe as traduções pelos delegates do Flutter. |
| `ui/shell`, `ui/files`, `ui/favorites` | Abas, drawer, navegação por pasta, seleção e apresentação das coleções. |
| `AppState` | Coordena estado da sessão, carregamento de seriais, metadados, mutações, transferências e miniaturas. |
| [Domínio de biblioteca](../lib/src/features/library/domain) | Classifica formatos e calcula totais por lista, entrada incremental ou agregado de serial. |
| `SerialIndexService`, `FolderSerialRepository` | Conciliam índices de pastas e favoritos, serializam atualizações por pasta e persistem os bytes autenticados. |
| `DiscordRestStorageService` | Descobre canais, lê e grava metadados, transporta anexos, coordena armazenamento compartilhado e abre fontes de vídeo. |
| `ui/preview`, `PreviewLoadCoordinator` | O visualizador apresenta mídia e documentos. O coordenador prioriza pedidos de miniaturas e gerencia cancelamento e concorrência. |
| `ResourceBudgetController` | Calcula limites por tipo de tarefa a partir da configuração e dos sinais de pressão e conectividade. |
| `BackupQueueService`, `GalleryBackupService` | Fila local, leitura da galeria após autorização, checkpoints e coordenação do backup. |

## Carregamento da biblioteca

1. O app lê as configurações e tenta abrir os seriais locais. O shell pode listar a pasta e o drawer pode mostrar totais com o cache disponível.
2. `AppState` usa o índice em `names` para localizar seriais em `serial` e metadados no fórum `folders`. Compara hashes e autentica os seriais baixados antes de incorporá-los ao cache.
3. A varredura de metadados reconcilia em segundo plano alterações ainda ausentes dos seriais. O estado decide quais árvores e entradas contam, e o acumulador deduplica por ID. Favoritos têm um serial virtual.
4. As telas consomem os totais e os cartões materializados. O detalhe de um arquivo pode ser hidratado pelo `namesMessageId`. Miniaturas existentes ou geradas usam a fila de prévias.

O protocolo de índices, metadados e recuperação está detalhado em [Sistema de seriais](serial_system.md).

## Rede e persistência

- A rede usa Dio para REST autenticado com `DiscordRateLimiter` e um cliente CDN separado. O fórum `files` guarda os anexos de payload e prévia. O cliente resolve os anexos pelos IDs registrados nos metadados.
- SQLite guarda configurações, metadados locais e estado operacional do armazenamento compartilhado. O esquema corrente é a versão 16 em `LocalDatabase`. Seriais e checkpoints de transferência usam arquivos locais. Token e chaves personalizadas ficam no armazenamento seguro da plataforma.
- `MetadataCodec` lê JSON legado e autentica o envelope V1 com AES-256-GCM e derivação HKDF-SHA256. `SerialMetadataTransport` envolve os bytes OSER nesse protocolo. `EncryptionService` trata separadamente os chunks de originais e prévias.
- Os testes podem injetar Dio e um adaptador local no transporte ou montar o shell com `Stage00Fixture`. A matriz de segurança e recuperação está no [protocolo de transferências](transfer_protocol.md).

## ADR de classificação e totais

**Decisão.** Manter a classificação e a aritmética em `features/library/domain`. A apresentação escolhe ícone e cor pelo formato da extensão. MIME e extensão são sinais independentes para miniaturas e contagens. Um arquivo com sinais conflitantes pode contar como imagem e vídeo.

O reconhecimento de mídia para a biblioteca precede a escolha de decodificador. `PreviewService` aplica as regras do visualizador em tela cheia.

O mesmo acumulador atende listas, varreduras e geração de seriais. A lista plana conta cada entrada. A varredura conta cada ID uma vez. Os bytes usam `storedSizeBytes` somente quando o tamanho atual é positivo. A contagem por extensão vazia e o desempate alfabético foram preservados.

Sem MIME de imagem, o resumo local aceita WBMP e o agregado gravado no serial aceita HEIC/HEIF. O serial conserva a extensão fornecida pelo modelo, enquanto o resumo local apara espaços. Ler um agregado existente preserva os números gravados. `AppState` reexporta `LibraryStorageSummary` e `FileTypeCount` para consumidores antigos.

## Acoplamentos remanescentes

Na revisão da Etapa 10, `app_state.dart` tem cerca de 7,4 mil linhas, `discord_rest_storage_service.dart` 5,4 mil além dos arquivos `part`, `organessonium_shell.dart` 2,9 mil e `preview_screen.dart` 2,3 mil. O diagrama representa o sentido desejado de dependências. Seis arquivos de UI ainda chegam a `AppScope` pela reexportação em `app.dart`, que também carrega telas. Novos consumidores podem importar `state/app_scope.dart` diretamente.

1. **Biblioteca.** O bootstrap local, a reconciliação, as mutações e a publicação de índices continuam coordenados por `AppState`. Ao mudar esse fluxo, preserve a ordem dos efeitos e os testes do serial antes de extrair a coordenação.
2. **Transferências.** O batcher, a leitura direta e a manutenção ganharam arquivos separados. Os `part` ainda compartilham estado privado com descoberta, journal e publicação. Use os testes de interrupção como fronteira antes de separar o cliente REST da recuperação. O serviço também resolve alguns rótulos de etapa via `AppLocalizations`. Novos erros de protocolo podem chegar como códigos e argumentos.
3. **Apresentação.** Shell e visualizador concentram transições, gestos e o ciclo de vida de controladores. Os testes de [observação do estado](state_observation.md) e [animações](shell_motion.md) delimitam o que precisa ser preservado se essas áreas mudarem.

Cada extração pode usar apenas as áreas de domínio, dados, aplicação ou apresentação que tiverem uma responsabilidade concreta. Consulte o [contrato de comportamento](behavior_contract.md) e as decisões sobre [bancada e CI](adr/0001-bancada-isolada.md) e [autoridade de recuperação](adr/0002-autoridade-de-recuperacao.md).
