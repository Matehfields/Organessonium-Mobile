# Política de Privacidade do Organessônium

**Última atualização: 17 de outubro de 2026**

Esta política descreve como o Organessônium trata dados quando você usa o
aplicativo Android. Ela foi elaborada a partir do comportamento atual do
código-fonte do aplicativo.

## 1\. Identificação e contato

O Organessônium é um projeto publicado sob o nome público Matehfields.

* Responsável pelo projeto: Mateus da Costa
* Contato de privacidade: matehfields@gmail.com

## 2\. Finalidade do aplicativo

O Organessônium permite organizar, enviar, baixar, visualizar e sincronizar
arquivos usando um bot e uma estrutura Discord configurados pelo próprio
usuário. O desenvolvedor não fornece um servidor de armazenamento próprio para
os arquivos. O Discord atua como infraestrutura externa escolhida e configurada
pelo usuário.

## 3\. Dados acessados e processados

Dependendo das funções usadas, o aplicativo pode processar:

* arquivos e documentos escolhidos manualmente pelo usuário;
* versões anteriores de arquivos preservadas quando o usuário escolhe
substituir um arquivo;
* fotos e vídeos dos álbuns escolhidos para o Backup da galeria;
* nomes, tipos MIME, tamanhos, datas e relações entre arquivos e pastas;
* miniaturas de imagens e prévias de vídeo em 480p geradas pelo aplicativo;
* identificadores técnicos de arquivos, pastas, mensagens, threads, canais,
fóruns, anexos, chunks e dispositivos sincronizados;
* um identificador aleatório da instalação, usado para controlar a escrita e a
limpeza dos pools compartilhados, sem derivação de identificadores de hardware;
* nome e tipo do dispositivo usados para organizar sincronizações;
* configurações do bot, servidor, canais e fóruns Discord;
* token do bot informado pelo usuário;
* estados e progresso de uploads, downloads, exclusões e retomadas;
* registros locais de erro, que podem incluir nome ou identificador do item,
mensagem de erro e stack trace.

O aplicativo não acessa contatos, SMS, histórico de chamadas, localização
precisa, microfone ou câmera por meio de permissões próprias.

## 4\. Arquivos enviados manualmente

O usuário escolhe arquivos pelo seletor de documentos do Android. O seletor
pode fornecer ao aplicativo acesso temporário ao item escolhido. O arquivo é
copiado para uma área privada temporária quando necessário, preparado,
criptografado conforme a seção 10 e enviado ao Discord configurado. A seleção
manual não depende de acesso amplo à biblioteca de áudio, fotos ou vídeos.

Ao encontrar um arquivo de mesmo nome na pasta de destino, o usuário pode
manter ambos, ignorar o novo arquivo ou substituir o existente. A substituição
preserva a versão anterior no histórico, que permite abrir, baixar ou restaurar
essas versões.

## 5\. Backup automático de fotos e vídeos

O Backup da galeria é opcional e começa somente após ação afirmativa do
usuário. Quando ativado, o aplicativo pode acessar fotos e vídeos dos álbuns
escolhidos, detectar novas mídias e colocá-las na fila de envio, inclusive por
trabalho periódico em segundo plano sujeito às limitações do Android.

Antes de solicitar acesso à galeria, o aplicativo informa quais mídias serão
acessadas, que novos itens poderão ser detectados em segundo plano e que o
destino é o Discord configurado pelo usuário. Nada é enviado pelo Backup da
galeria enquanto esse recurso estiver desativado. O usuário pode pausar ou
desativar o recurso e pode negar a permissão sem perder o upload manual.

## 6\. Metadados e estrutura de pastas

Para permitir listagem e navegação, o Organessônium envia ao Discord
metadados com informações estruturais como nome do arquivo ou pasta, tipo MIME,
tamanho, datas, identificadores, relações `folderId` e `parentFolderId`, IDs de
mensagens e threads, referências de chunks e prévias, favorito, cor de pasta,
tipo de dispositivo e descritores de criptografia.

Novas gravações desses metadados usam o envelope autenticado
`organessonium-metadata` V1, com AES-256-GCM e derivação HKDF-SHA256. O envelope
é enviado no corpo da mensagem ou como anexo técnico `metadata.json`, conforme
seu tamanho. O histórico de versões e as referências aos conteúdos anteriores
ficam dentro desse envelope; os conteúdos de cada versão mantêm seu formato
de criptografia original.

Novos uploads incluem hashes SHA-256 do conteúdo e de cada parte nos metadados
criptografados e nos checkpoints locais, para verificar integridade. Esses
hashes não são chaves de criptografia, não são enviados a serviços adicionais
e não são registrados nos logs do aplicativo.

Índices binários chamados de seriais também contêm informações estruturais de
pastas e seus filhos. Novos seriais são enviados dentro do mesmo envelope
criptografado e possuem verificação SHA-256 dos bytes transmitidos. Metadados
e seriais legados continuam legíveis sem serem regravados apenas pela leitura.
As limitações do modo padrão e dos dados legados estão nas seções 10 e 11.

## 7\. Configuração e token do Discord

O usuário fornece o token de um bot Discord e identifica ou permite localizar
os canais e fóruns utilizados. O token é armazenado por `flutter\_secure\_storage`,
que usa o armazenamento seguro oferecido pela plataforma. O token é enviado ao
Discord para autenticar chamadas REST e, quando a presença do bot está ativa,
para autenticar a conexão com o Discord Gateway.

IDs e nomes de canais, preferências e outras configurações não secretas são
armazenados localmente em banco SQLite. O Organessônium não envia o token a um
servidor próprio do desenvolvedor. Como toda credencial de bot, ele deve ser
mantido em segredo e revogado no Discord se houver suspeita de exposição.

## 8\. Dados armazenados localmente

O aplicativo mantém, conforme necessário:

* token do bot e chaves personalizadas no armazenamento seguro da plataforma;
* preferências, IDs, nomes de canais, filas e índices em banco SQLite privado;
* checkpoints de transferências em arquivos JSON privados e gravados de forma
atômica;
* seriais, miniaturas, prévias, cópias offline e arquivos temporários em
diretórios locais do aplicativo;
* downloads, chaves de recuperação exportadas e alguns logs de diagnóstico em
pastas públicas escolhidas ou destinadas a exportação.

O cache de seriais conserva os bytes recebidos do Discord, inclusive o
envelope criptografado quando presente. A criptografia dos dados remotos não
significa que todos os dados locais estejam criptografados: preferências,
checkpoints, miniaturas decodificadas, prévias e arquivos reconstruídos podem
permanecer legíveis no armazenamento local. O Android protege a área privada
do aplicativo com seus mecanismos de isolamento.

Os logs são limitados em tamanho e não são enviados automaticamente a um
serviço de analytics ou crash reporting. Eles podem, porém, conter nomes ou IDs
de arquivos e detalhes técnicos de erros. O usuário deve revisar um log antes de
compartilhá-lo.

Chunks novos podem compartilhar uma mensagem Discord, com até dez anexos.
Cada chunk mantém sua criptografia e autenticação independentes; os metadados
criptografados relacionam índices, mensagens e IDs dos anexos. A organização
não altera o destino dos arquivos nem envia chaves de conteúdo ao Discord.

Arquivos de até 1 GiB podem compartilhar posts de armazenamento com outros
arquivos, limitados a 256 identificadores de arquivo por pool. O catálogo,
as reservas, os planos/recibos de envio e as referências de leitura e limpeza
são metadados técnicos criptografados no Discord configurado. A identificação
da instalação separa a autorização de escrita e limpeza entre instalações;
ela não modifica as chaves criptográficas.

A preparação mantém temporariamente os chunks cifrados do lote em envio.
Downloads interrompidos podem conservar um trecho já autenticado e reconstruído,
legível na área privada, para retomada. Esses temporários gerenciados são removidos
na conclusão ou quando a limpeza puder confirmar que não são necessários à
retomada. Uma resposta de upload incerta pode exigir a preservação dos bytes
cifrados até a reconciliação dos planos e recibos, inclusive após cancelamento
ou remoção de histórico.

## 9\. Transferências e processamento em segundo plano

Uploads e downloads iniciados pelo usuário podem manter uma notificação
persistente do Android enquanto há trabalho ativo. O aplicativo salva
checkpoints para que uma interrupção não seja marcada como conclusão. Se o
Android aplicar o limite de tempo de um serviço `dataSync`, o serviço encerra a
execução em primeiro plano e a transferência não terminal é marcada como
recuperável.

O backup automático usa trabalho periódico do Android e respeita as opções de
backup, tipos de mídia, rede, bateria e pausa configuradas. Reiniciar o aparelho
não inicia indiscriminadamente um upload em serviço de primeiro plano.

## 10\. Criptografia

Para novos uploads, o Organessônium criptografa antes do envio os bytes do
arquivo original, cada chunk, miniaturas de imagem e chunks de prévia de vídeo
em 480p. O formato atual usa AES-256-GCM, com nonce novo para cada payload e
autenticação do cabeçalho. A chave de cada arquivo é derivada com HKDF-SHA256 a
partir de uma chave mestre, do `fileId` e de um salt aleatório por arquivo.

Existem dois modos:

1. **Padrão:** a chave mestre é derivada de uma identidade estável embutida no
protocolo. Esse modo facilita a interoperabilidade, mas essa identidade não
é um segredo do usuário. Portanto, o modo padrão não deve ser descrito como
ponta a ponta, zero knowledge ou inacessível ao desenvolvedor.
2. **Personalizado:** a chave mestre é derivada da senha do usuário com
PBKDF2-HMAC-SHA256, com 600.000 iterações e salt aleatório de 16 bytes, e fica
no armazenamento seguro do dispositivo. Chaves já armazenadas por versões
anteriores são preservadas. Arquivos de recuperação exportados contêm a
chave mestre e devem ser protegidos pelo usuário; o formato atual é `OEK1`,
e a importação também aceita o formato legado `ORGKEY`.

O aplicativo não envia a senha ou a chave mestre personalizada ao Discord. O
desenvolvedor não possui um serviço de custódia ou recuperação dessas chaves.
Perder a chave armazenada e o arquivo de recuperação pode tornar dados no
modo personalizado irrecuperáveis. Configurar a mesma senha separadamente em
outro dispositivo não garante a mesma chave, pois a derivação usa um salt
aleatório. Para acessar esses dados em outro dispositivo, importe a chave de
recuperação correspondente.

## 11\. Informações que não são criptografadas pelo aplicativo

O Discord continua recebendo identificadores de canais, mensagens e threads,
datas de envio, tamanhos dos anexos e informações de tráfego. O cabeçalho do
envelope revela versão, algoritmo, modo de chave, salt, nonce e dados de
verificação; ele não contém a senha ou a chave mestre personalizada. Novos
posts e anexos usam nomes técnicos que não expõem o nome original do arquivo.

No modo padrão, a chave é derivada de informação embutida no protocolo, e
quem conhece essa informação pode decifrar os metadados, seriais e conteúdos
desse modo. A proteção de confidencialidade com segredo do usuário depende
do modo personalizado e da proteção da chave correspondente.

Metadados e seriais antigos podem continuar legíveis, e conteúdos antigos
sem descritor de criptografia podem permanecer em texto simples. Ler um item
legado não criptografa automaticamente suas mensagens ou anexos. A
criptografia de transporte HTTPS/TLS é usada nas comunicações com o Discord,
mas não altera essas limitações.

## 12\. Serviços externos e compartilhamento

O Discord recebe as requisições de API, metadados e anexos enviados pelo bot.
Também pode receber informações normais de conexão, como endereço IP e dados
técnicos necessários ao serviço. O tratamento realizado pelo Discord está
sujeito aos termos, políticas, retenção e medidas de segurança do próprio
Discord.

Quando o usuário escolhe abrir ou compartilhar um arquivo com outro aplicativo,
o aplicativo de destino também passa a tratar esse conteúdo. O link público do
projeto no GitHub e a política de privacidade podem ser abertos no navegador por
ação do usuário. O Organessônium não incorpora Firebase, Analytics, Crashlytics,
AdMob, Sentry ou SDK de publicidade e atribuição.

## 13\. Retenção e exclusão

Dados privados locais permanecem enquanto o aplicativo estiver instalado ou
até serem limpos pelas funções disponíveis. Caches e temporários podem ser
substituídos ou removidos durante o uso. Downloads, logs exportados e arquivos
de recuperação em armazenamento público permanecem até o usuário apagá-los.

As versões anteriores preservadas ao substituir um arquivo permanecem no
Discord, junto com seus anexos, prévias e metadados, até a exclusão definitiva.
Restaurar uma versão anterior não apaga as demais: a versão que era atual
também passa a fazer parte do histórico.

Mover um arquivo ou pasta para a Lixeira altera seus metadados e índices,
preservando conteúdos, prévias e versões para restauração. A Lixeira usa um
índice separado no Discord e não aplica expiração automática.

A exclusão definitiva registra uma intenção de limpeza antes de remover os
metadados do item. A remoção física verifica referências da versão atual,
histórico, sincronização e leituras ativas ou recuperáveis. Em posts
compartilhados, remove somente os anexos sem referências, preservando os
outros arquivos e o post. Quando o pool pertence a outra instalação ou ainda
há uma referência ativa, a limpeza física permanece pendente até que a
instalação responsável possa executá-la com segurança. A operação de pasta pode ocorrer em fila e ser retomada em caso de
falha. O item é ocultado localmente durante a exclusão. A retenção adicional
de cópias temporárias e backups pelo Discord depende das políticas do serviço.

Desinstalar o Organessônium normalmente remove os dados privados do aplicativo,
mas não remove automaticamente:

* arquivos, metadados, canais ou mensagens já enviados ao Discord;
* downloads e outros arquivos exportados para pastas públicas;
* chaves de recuperação exportadas;
* logs copiados para armazenamento público.

Para remover dados remotos após a desinstalação, o usuário deve reinstalar e
configurar o aplicativo ou administrar diretamente o servidor Discord e o bot.

## 14\. Permissões Android

O aplicativo pode solicitar:

* **Internet e estado da rede:** conexão com as APIs e CDN do Discord e aplicação
de restrições de rede;
* **Fotos e vídeos:** somente para o Backup da galeria, após ativação explícita;
* **Notificações:** mostrar progresso de uploads/downloads e estado do backup;
* **Serviço em primeiro plano de sincronização:** manter transferências
iniciadas pelo usuário visíveis e em andamento quando permitido pelo Android;
* **Inicialização concluída e wake lock:** reagendamento seguro do trabalho
periódico pelo WorkManager;
* **Armazenamento legado:** compatibilidade limitada a versões antigas do
Android.

## 15\. Analytics, publicidade e venda de dados

O código atual não contém analytics, publicidade, rastreamento de atribuição ou
crash reporting externo. O desenvolvedor não vende dados pessoais. O uso das
funcionalidades solicitadas pelo usuário pode envolver a transmissão de dados
ao Discord ou a aplicativos escolhidos pelo próprio usuário. Essa transmissão
é necessária para executar as funções solicitadas e não constitui venda de dados.

## 16\. Segurança e limitações

São utilizadas conexões HTTPS/WSS, armazenamento seguro da plataforma para
segredos, criptografia autenticada para novos payloads e gravação atômica de
checkpoints. Nenhum sistema é imune a falhas. A segurança também depende do
dispositivo, da senha e chave escolhidas, da proteção do token do bot, das
permissões do servidor Discord e da disponibilidade do serviço externo.

## 17\. Direitos e escolhas do usuário

O usuário pode deixar de usar o backup, revogar permissões Android, apagar
arquivos pelo aplicativo, administrar diretamente o servidor Discord, limpar
dados locais ou desinstalar o aplicativo. Solicitações relacionadas ao
desenvolvedor ou ao projeto, dúvidas sobre esta política ou exercício de
direitos aplicáveis devem ser encaminhadas ao contato de privacidade
indicado na seção 1.

## 18\. Alterações desta política

Esta política pode ser atualizada quando o funcionamento do aplicativo, os
serviços externos ou os requisitos aplicáveis mudarem. A data de atualização no
início do documento será revisada, e alterações relevantes deverão acompanhar
a versão publicada do aplicativo e da página pública.
