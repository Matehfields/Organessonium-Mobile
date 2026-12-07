# Declaração de acesso a fotos e vídeos

## Caso de uso principal

O Organessonium é um gerenciador e sincronizador de arquivos que oferece um
Backup da galeria opcional. Quando o usuário ativa esse recurso, escolhe os tipos
de mídia e pode selecionar álbuns/pastas. O aplicativo precisa consultar esses
álbuns posteriormente para identificar novas fotos e vídeos e colocá-los no
backup Discord configurado pelo próprio usuário.

O acesso amplo a fotos e vídeos é usado somente para essa detecção contínua. Ele
não é solicitado ao abrir o aplicativo e não é necessário para uploads manuais.
Uploads pontuais usam o seletor de documentos do Android.

## Por que o Photo Picker não substitui esse acesso

O Photo Picker atende à escolha pontual de itens. O Backup da galeria precisa
identificar automaticamente mídias que surgirem depois da configuração inicial,
sem exigir que o usuário escolha individualmente cada nova foto ou vídeo. Por
isso, o picker não substitui o acesso necessário para esse recurso contínuo.

## Transparência e controle

1. O usuário abre Sincronização e tenta ativar o Backup da galeria.
2. O app explica que acessará fotos e vídeos dos álbuns escolhidos, poderá
   detectar novas mídias em segundo plano e as enviará ao Discord configurado.
3. O usuário escolhe "Ativar backup" ou cancela.
4. Somente após a ação afirmativa o Android solicita a permissão.
5. Recusa não causa crash e não impede upload manual.
6. O usuário pode pausar ou desativar o backup.
7. Nada é enviado por esse recurso enquanto estiver desativado.

## Permissões declaradas

- `READ_MEDIA_IMAGES`: localizar novas imagens nos álbuns configurados.
- `READ_MEDIA_VIDEO`: localizar novos vídeos nos álbuns configurados.
- `READ_MEDIA_AUDIO`: não é declarado. Áudio só entra por seleção manual no SAF.
- Permissões legadas de armazenamento permanecem limitadas a versões antigas do
  Android para compatibilidade.

## Texto sugerido para o Play Console

> O Organessonium oferece um Backup da galeria opcional. Após ativação explícita,
> o usuário escolhe os tipos de mídia, fotos e/ou vídeos, e os álbuns que deseja
> sincronizar. O app precisa
> consultar esses álbuns ao longo do tempo para detectar novas mídias e enviá-las
> ao armazenamento Discord configurado pelo usuário. O acesso é solicitado apenas
> após divulgação e ação afirmativa ao ativar o recurso, escolher álbuns ou iniciar
> uma sincronização manual. Ele pode ser recusado ou revogado e não é usado por
> uploads manuais. O Photo Picker não substitui a detecção de novas mídias criadas
> depois da seleção inicial.

Antes do envio, gravar uma demonstração que mostre a divulgação, o botão
afirmativo, a permissão Android, a escolha de álbuns e a opção de desativar.
