# Dispositivos sincronizados

Este documento define o contrato multiplataforma da aba **Dispositivos** do
Organessonium. Ela e separada do Drive principal e mostra as origens de
sincronizacao, sem publicar presenca, heartbeat ou status online.

## Armazenamento

- `names`: canal de texto com um mapping leve `folderIndex` v2 por pasta.
- `files`: forum com arquivos, chunks e previews.
- `folders`: forum com um thread de metadados por pasta.
- `serial`: canal com os indices binarios individuais das pastas.
- Nao existe fallback entre esses canais.
- A raiz sincronizada usa o ID reservado `synchronized`, possui thread proprio
  em `folders` e e resolvida diretamente pelo seu mapping em `names`.

Somente a pasta que representa um aparelho recebe `deviceType`. O campo e
omitido de qualquer pasta comum.

Telefone:

```json
{"folderId":"<uuid>","name":"Galaxy S26 Ultra de Mateus","createdAt":"2026-07-22T12:00:00Z","parentFolderId":"synchronized","folderColor":"#C4C7C5","deviceType":"phone","schemaVersion":2,"entryType":"folder"}
```

PC:

```json
{"folderId":"<uuid>","name":"DESKTOP-AT28059","createdAt":"2026-07-22T12:00:00Z","parentFolderId":"synchronized","folderColor":"#C4C7C5","deviceType":"pc","schemaVersion":2,"entryType":"folder"}
```

Nao devem ser enviados `deviceType: null`, strings vazias ou campos de
identidade em arquivos e pastas normais.

## Estrutura

Um telefone possui uma unica origem de sincronizacao. Fotos e videos ficam
diretamente sob a pasta do telefone:

```text
synchronized/
  Galaxy S26 Ultra de Mateus [phone]/
    foto.jpg
    video.mp4
```

Um PC pode sincronizar mais de uma pasta. Por isso, cada origem configurada fica
como pasta comum dentro da pasta do PC:

```text
synchronized/
  DESKTOP-AT28059 [pc]/
    Documentos/
    Projetos/
```

Os arquivos sempre usam o ID logico do pai em `parentFolderId`; caminhos nunca
sao gravados no JSON. Binarios e previews continuam somente em `files`.

## Compatibilidade

Clientes antigos do Android criavam albuns como `Recent` diretamente sob
`synchronized`. O cliente novo pode agrupar essas pastas legadas visualmente
sob o telefone local, sem inventar campos no metadado antigo. Novos uploads
devem usar a estrutura tipada.

## Outras plataformas

Cada cliente deve:

1. obter o nome visivel do aparelho no sistema;
2. criar ou reutilizar sua pasta sob `synchronized`;
3. gravar `deviceType` apenas nessa pasta;
4. usar `phone` para Android/iOS e `pc` para Windows/Linux/macOS;
5. em telefones, enviar arquivos diretamente para a pasta do aparelho;
6. em PCs, criar uma pasta normal por origem sincronizada;
7. manter configuracao e fila apenas localmente.

O Android usa o application ID `com.matehfields.organessonium`.
