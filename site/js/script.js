'use strict';

const I18N = {
    'pt-BR': {
        documentTitle:'Organessônium | Site oficial',
        policyDocumentTitle:'Organessônium | Política de Privacidade',
        navLabel:'Seções do site',
        navHome:'Início',
        navFlow:'Funcionamento',
        navFeatures:'Recursos',
        navMobile:'Mobile',
        navEditor:'Editor e prévias',
        navReleases:'Releases',
        navPrivacy:'Política',
        languageButton:'Português',
        themeToggle:'Alternar tema',
        downloadLabel:'Downloads do Organessônium',
        downloadJar:'Download .jar',
        downloadExe:'.exe portátil',
        downloadInstaller:'Instalador',
        downloadApk:'Download .apk',
        downloadSource:'Código fonte .zip',
        releaseMoreLink:'Código fonte e outros releases',
        heroEyebrow:'Gerenciador de arquivos com Discord como armazenamento',
        heroLead:'O Organessônium transforma canais do Discord em uma biblioteca navegável: você envia arquivos, organiza tudo em pastas, pré-visualiza arquivos e baixa os itens de volta quando precisar. A interface foi feita para parecer familiar, próxima de um explorador de arquivos moderno.',
        heroPrimary:'Entender o fluxo',
        heroSecondary:'Ver recursos',
        mockLabel:'Prévia simplificada da interface do Organessônium',
        mockPath:'Raiz / Estudos',
        mockSearch:'Pesquisar em Organessônium...',
        mockFolder:'Documentos',
        mockSelected:'2 selecionados',
        mockDownload:'Baixar',
        mockMove:'Mover',
        mockDelete:'Apagar',
        mockClear:'Limpar seleção',
        mockStatusLeft:'2 selecionados',
        mockStatusRight:'Arraste para mover ou solte arquivos para enviar',
        flowEyebrow:'Como funciona',
        flowTitle:'Um app local usando o Discord como cofre de arquivos',
        flowLead:'O Organessônium não é só uma tela bonita em cima de anexos. Ele mantém um índice, reconstrói arquivos divididos, carrega miniaturas e conversa com o bot para transformar threads em itens navegáveis.',
        flow1Title:'Conexão inicial',
        flow1Text:'Você cola apenas o token do bot; o Organessônium encontra sozinho os canais necessários no servidor.',
        flow2Title:'Upload em threads',
        flow2Text:'Ao enviar um arquivo, o app cria uma publicação no fórum. Se passar de 10 MB, ele divide em partes e envia em sequência.',
        flow3Title:'Índice pesquisável',
        flow3Text:'O canal <code>names</code> guarda nome, tamanho, data, pasta, cor e ID da thread para o app listar tudo rapidamente.',
        flow4Title:'Download e remontagem',
        flow4Text:'Na volta, o app baixa os anexos com threads configuráveis, junta as partes e entrega o arquivo final no destino escolhido.',
        featuresEyebrow:'Recursos do app',
        featuresTitle:'O essencial de um explorador de arquivos, com extras próprios',
        featuresLead:'A experiência foi pensada para uso frequente: arrastar, selecionar, abrir prévias, editar Markdown, organizar pastas e acompanhar transferências sem precisar lidar diretamente com o Discord.',
        featureUploadTitle:'Arraste para enviar',
        featureUploadText:'Solte arquivos na janela ou use o botão de upload. Também dá para enviar pastas inteiras e manter a estrutura organizada.',
        featureSelectTitle:'Seleção como no Explorer',
        featureSelectText:'Clique, arraste o mouse e marque vários itens com um retângulo de seleção, parecido com o Windows Explorer.',
        featureMoveTitle:'Mover por arrasto',
        featureMoveText:'Depois de selecionar, arraste arquivos para pastas ou para a raiz. O app mostra um fantasma visual do item sendo movido.',
        featureTabsTitle:'Abas de navegação',
        featureTabsText:'O app usa abas para alternar entre arquivos e áreas abertas, como o editor Markdown, sem perder o ponto onde você estava.',
        featurePdfTitle:'Prévia de PDFs',
        featurePdfText:'PDFs são renderizados em páginas, com carregamento progressivo e camada de texto selecionável quando disponível.',
        featureMobileTitle:'Versão mobile Flutter',
        featureMobileText:'A versão Android tem interface pensada para toque e distribuição por APK.',
        featureMarkdownTitle:'Editor Markdown integrado',
        featureMarkdownText:'Arquivos <code>.md</code> podem ser abertos em uma área própria, com modo visual, Markdown puro, toolbar e salvamento automático.',
        featureSearchTitle:'Busca e ordenação',
        featureSearchText:'Pesquise por nome e alterne a listagem por nome, tamanho ou data. A interface mantém modos de grade e lista.',
        featureLanguageTitle:'Português, inglês e ajustes finos',
        featureLanguageText:'A interface tem versões em português e inglês, tema claro/escuro, tamanho de cards, prévias, animações e desempenho configuráveis.',
        featureCacheTitle:'Cache local no PC',
        featureCacheText:'A versão desktop usa SQLite local para guardar configurações e dados auxiliares sem depender da rede para tudo.',
        featureImagePreviewTitle:'Prévia de imagens',
        featureImagePreviewText:'Imagens podem ser abertas no app com visualização rápida, útil para conferir arquivos antes de baixar ou mover.',
        featureEcosystemTitle:'Ecossistema multiplataforma',
        featureEcosystemText:'Desktop e Android seguem a mesma biblioteca de arquivos, com versões separadas para cada ambiente.',
        mobileEyebrow:'Versão mobile',
        mobileTitle:'Interface Android feita em Flutter',
        mobileLead:'A versão mobile faz parte do mesmo ecossistema do desktop: buscar, abrir arquivos, enviar itens, acompanhar transferências e navegar pela biblioteca com interface própria para toque.',
        mobileMockLabel:'Prévia da interface mobile do Organessônium',
        mobileSearch:'Pesquisar no Organessônium',
        mobileControlsLabel:'Modos de visualização',
        mobileViewGrid:'Grade',
        mobileViewList:'Lista',
        mobileSort:'Ordenar',
        mobileNavFiles:'Arquivos',
        mobileNavRecent:'Recentes',
        mobileNavTransfers:'Transferências',
        mobileNoteSearchTitle:'Busca na mão',
        mobileNoteSearchText:'A tela inicial usa uma barra grande de pesquisa, menu lateral e logo no canto, como no app Flutter.',
        mobileNoteUploadTitle:'Upload por toque',
        mobileNoteUploadText:'O botão flutuante abre as ações de enviar arquivo ou criar pasta, sem depender de arrastar e soltar.',
        mobileNoteNavTitle:'Navegação inferior',
        mobileNoteNavText:'Arquivos, recentes e transferências ficam fixos na parte de baixo, seguindo o fluxo do aplicativo Android.',
        editorEyebrow:'Editor e prévias',
        editorTitle:'Abrir arquivos sem sair do Organessônium',
        editorLead:'As prévias evitam downloads desnecessários. Imagens, vídeos, textos, PDFs e compactados aparecem no próprio app; Markdown ganhou um fluxo especial para leitura, edição e salvamento.',
        editorSearch:'Pesquisar em Organessônium...',
        editorTabFiles:'Arquivos',
        editorTabMarkdown:'Editor Markdown',
        editorDocumentLabel:'Documento',
        editorSaved:'Salvo agora',
        editorTitleGroup:'Título',
        editorFormatGroup:'Formatar',
        editorBold:'Negrito',
        editorItalic:'Itálico',
        editorQuote:'Citação',
        editorCode:'Código',
        editorInsertGroup:'Inserir',
        editorList:'Lista',
        editorImage:'Imagem',
        editorViewGroup:'Visualizar',
        markdownSampleTitle:'Planejamento',
        markdownSampleLead:'<strong>Objetivo:</strong> organizar arquivos do projeto e manter notas junto dos anexos.',
        markdownSampleItem1:'Prévia rápida de PDF',
        markdownSampleItem2:'Upload por arrastar e soltar',
        markdownSampleItem3:'Seleção múltipla com o mouse',
        markdownSampleBody:'Editor de Markdown no Organessônium, com abas, toolbar e salvamento automático.',
        previewPdfTitle:'PDFs paginados',
        previewPdfText:'O app renderiza páginas, mostra progresso e permite alternar entre arquivos pré-visualizáveis.',
        previewTextTitle:'Textos e Markdown',
        previewTextText:'Arquivos de texto e .md continuam abrindo no app para leitura rápida, edição e salvamento quando fizer sentido.',
        previewArchiveTitle:'Compactados listáveis',
        previewArchiveText:'Arquivos ZIP e outros compactados compatíveis mostram uma lista de entradas antes do download completo.',
        releasesDocumentTitle:'Organessônium | Releases',
        releasesEyebrow:'Arquivos de release',
        releasesTitle:'Downloads e código fonte',
        releasesLead:'Baixe a variante certa do Organessônium. Java é a base original, Windows é a versão desktop atual e Flutter é a versão Android.',
        backToHome:'Voltar ao site',
        seePackages:'Ver pacotes',
        releaseSummaryTitle:'3 pacotes',
        releaseSummaryText:'Java, Windows e Android. Cada variante tem binário e código fonte separados quando disponível.',
        releaseGridEyebrow:'Pacotes disponíveis',
        releaseGridTitle:'Escolha a versão',
        releaseGridLead:'Use o pacote pronto para testar ou instalar. O código fonte fica separado para quem quer compilar ou modificar.',
        releaseJavaTag:'Java',
        releaseJavaTitle:'Desktop Java',
        releaseJavaText:'JAR da versão original. Requer Java instalado.',
        releaseJavaDownloads:'Downloads Java',
        releaseCsharpTag:'Windows',
        releaseCsharpTitle:'Desktop Windows',
        releaseCsharpText:'Executável para Windows com WebView2. Pode rodar portátil ou via instalador.',
        releaseCsharpDownloads:'Downloads C# e WebView2',
        releaseFlutterTag:'Android',
        releaseFlutterTitle:'Mobile Flutter',
        releaseFlutterText:'APK Android para instalação quando houver build disponível.',
        releaseFlutterDownloads:'Downloads Flutter',
        footerMade:'Feito por',
        footerPrivacy:'Política de Privacidade',
        footerLegalLabel:'Links legais'
    },
    en: {
        documentTitle:'Organessônium | Official site',
        policyDocumentTitle:'Organessônium | Privacy Policy',
        navLabel:'Site sections',
        navHome:'Home',
        navFlow:'How it works',
        navFeatures:'Features',
        navMobile:'Mobile',
        navEditor:'Editor and previews',
        navReleases:'Releases',
        navPrivacy:'Policy',
        languageButton:'English',
        themeToggle:'Toggle theme',
        downloadLabel:'Organessônium downloads',
        downloadJar:'Download .jar',
        downloadExe:'Portable .exe',
        downloadInstaller:'Installer',
        downloadApk:'Download .apk',
        downloadSource:'Source code .zip',
        releaseMoreLink:'Source code and other releases',
        heroEyebrow:'File manager using Discord as storage',
        heroLead:'Organessônium turns Discord channels into a browsable library: you upload files, organize everything into folders, preview files, and download items back whenever you need them. The interface is designed to feel familiar, close to a modern file explorer.',
        heroPrimary:'Understand the flow',
        heroSecondary:'See features',
        mockLabel:'Simplified preview of the Organessônium interface',
        mockPath:'Root / Studies',
        mockSearch:'Search in Organessônium...',
        mockFolder:'Documents',
        mockSelected:'2 selected',
        mockDownload:'Download',
        mockMove:'Move',
        mockDelete:'Delete',
        mockClear:'Clear selection',
        mockStatusLeft:'2 selected',
        mockStatusRight:'Drag to move or drop files to upload',
        flowEyebrow:'How it works',
        flowTitle:'A local app using Discord as a file vault',
        flowLead:'Organessônium is not just a nice layer over attachments. It keeps an index, rebuilds split files, loads thumbnails, and talks to the bot to turn threads into browsable items.',
        flow1Title:'Initial connection',
        flow1Text:'You only paste the bot token; Organessônium finds the required server channels by itself.',
        flow2Title:'Uploads in threads',
        flow2Text:'When you upload a file, the app creates a forum post. If it is larger than 10 MB, it splits the file into parts and sends them in order.',
        flow3Title:'Searchable index',
        flow3Text:'The <code>names</code> channel stores name, size, date, folder, color, and thread ID so the app can list everything quickly.',
        flow4Title:'Download and rebuild',
        flow4Text:'On download, the app fetches attachments with configurable threads, joins the parts, and delivers the final file to the chosen destination.',
        featuresEyebrow:'App features',
        featuresTitle:'The essentials of a file explorer, with its own extras',
        featuresLead:'The experience is designed for frequent use: drag, select, open previews, edit Markdown, organize folders, and track transfers without dealing directly with Discord.',
        featureUploadTitle:'Drag to upload',
        featureUploadText:'Drop files into the window or use the upload button. You can also upload whole folders while keeping the structure organized.',
        featureSelectTitle:'Explorer-like selection',
        featureSelectText:'Click, drag the mouse, and select multiple items with a selection rectangle, similar to Windows Explorer.',
        featureMoveTitle:'Move by dragging',
        featureMoveText:'After selecting items, drag files into folders or back to the root. The app shows a visual drag ghost for the item being moved.',
        featureTabsTitle:'Navigation tabs',
        featureTabsText:'The app uses tabs to switch between files and open areas, such as the Markdown editor, without losing where you were.',
        featurePdfTitle:'PDF previews',
        featurePdfText:'PDFs are rendered as pages, with progressive loading and selectable text layer when available.',
        featureMobileTitle:'Flutter mobile version',
        featureMobileText:'The Android version has a touch-first interface and APK distribution.',
        featureMarkdownTitle:'Integrated Markdown editor',
        featureMarkdownText:'<code>.md</code> files can open in their own area, with visual mode, raw Markdown, a toolbar, and autosave.',
        featureSearchTitle:'Search and sorting',
        featureSearchText:'Search by name and sort the listing by name, size, or date. The interface keeps both grid and list modes.',
        featureLanguageTitle:'Portuguese, English, and fine tuning',
        featureLanguageText:'The interface has Portuguese and English versions, light/dark theme, card sizes, previews, animations, and configurable performance settings.',
        featureCacheTitle:'Local cache on PC',
        featureCacheText:'The desktop version uses local SQLite storage for settings and helper data, so not everything depends on the network.',
        featureImagePreviewTitle:'Image previews',
        featureImagePreviewText:'Images can open inside the app with quick preview, useful before downloading or moving files.',
        featureEcosystemTitle:'Multiplatform ecosystem',
        featureEcosystemText:'Desktop and Android follow the same file-library idea, with separate builds for each environment.',
        mobileEyebrow:'Mobile version',
        mobileTitle:'Android interface built in Flutter',
        mobileLead:'The mobile version is part of the same desktop ecosystem: search, open files, upload items, track transfers, and browse the library with a touch-first interface.',
        mobileMockLabel:'Preview of the Organessônium mobile interface',
        mobileSearch:'Search Organessônium',
        mobileControlsLabel:'View modes',
        mobileViewGrid:'Grid',
        mobileViewList:'List',
        mobileSort:'Sort',
        mobileNavFiles:'Files',
        mobileNavRecent:'Recent',
        mobileNavTransfers:'Transfers',
        mobileNoteSearchTitle:'Search at hand',
        mobileNoteSearchText:'The home screen uses a large search bar, side menu, and logo in the corner, matching the Flutter app.',
        mobileNoteUploadTitle:'Touch upload',
        mobileNoteUploadText:'The floating button opens actions to upload a file or create a folder, without relying on drag and drop.',
        mobileNoteNavTitle:'Bottom navigation',
        mobileNoteNavText:'Files, recent items, and transfers stay fixed at the bottom, following the Android app flow.',
        editorEyebrow:'Editor and previews',
        editorTitle:'Open files without leaving Organessônium',
        editorLead:'Previews avoid unnecessary downloads. Images, videos, text files, PDFs, and archives appear inside the app; Markdown has a special flow for reading, editing, and saving.',
        editorSearch:'Search in Organessônium...',
        editorTabFiles:'Files',
        editorTabMarkdown:'Markdown editor',
        editorDocumentLabel:'Document',
        editorSaved:'Saved now',
        editorTitleGroup:'Title',
        editorFormatGroup:'Format',
        editorBold:'Bold',
        editorItalic:'Italic',
        editorQuote:'Quote',
        editorCode:'Code',
        editorInsertGroup:'Insert',
        editorList:'List',
        editorImage:'Image',
        editorViewGroup:'Preview',
        markdownSampleTitle:'Planning',
        markdownSampleLead:'<strong>Goal:</strong> organize project files and keep notes next to attachments.',
        markdownSampleItem1:'Fast PDF preview',
        markdownSampleItem2:'Drag-and-drop upload',
        markdownSampleItem3:'Multiple selection with the mouse',
        markdownSampleBody:'Markdown editing in Organessônium, with tabs, a toolbar, and autosave.',
        previewPdfTitle:'Paginated PDFs',
        previewPdfText:'The app renders pages, shows progress, and lets you move between previewable files.',
        previewTextTitle:'Text and Markdown files',
        previewTextText:'Text files and .md notes still open inside the app for quick reading, editing, and saving when it makes sense.',
        previewArchiveTitle:'Browsable archives',
        previewArchiveText:'ZIP files and other compatible archives show their entries before a full download.',
        releasesDocumentTitle:'Organessônium | Releases',
        releasesEyebrow:'Release files',
        releasesTitle:'Downloads and source code',
        releasesLead:'Download the right Organessônium variant. Java is the original base, Windows is the current desktop build, and Flutter is the Android version.',
        backToHome:'Back to site',
        seePackages:'See packages',
        releaseSummaryTitle:'3 packages',
        releaseSummaryText:'Java, Windows, and Android. Each variant has separate binaries and source code when available.',
        releaseGridEyebrow:'Available packages',
        releaseGridTitle:'Choose a version',
        releaseGridLead:'Use a ready package to test or install. Source code is separate for compiling or modifying.',
        releaseJavaTag:'Java',
        releaseJavaTitle:'Java desktop',
        releaseJavaText:'JAR for the original version. Requires Java installed.',
        releaseJavaDownloads:'Java downloads',
        releaseCsharpTag:'Windows',
        releaseCsharpTitle:'Windows desktop',
        releaseCsharpText:'Windows executable with WebView2. Runs as portable or through the installer.',
        releaseCsharpDownloads:'C# and WebView2 downloads',
        releaseFlutterTag:'Android',
        releaseFlutterTitle:'Flutter mobile',
        releaseFlutterText:'Android APK for installation when a build is available.',
        releaseFlutterDownloads:'Flutter downloads',
        footerMade:'Made by',
        footerPrivacy:'Privacy Policy',
        footerLegalLabel:'Legal links',
        policyMetaDescription:'How Organessônium handles data in the Android application.',
        policySkip:'Skip to the policy',
        policySidebarLabel:'Policy topics',
        policyOnPage:'On this page',
        policyReadingTime:'9 min read',
        policyTocLabel:'Quick links to policy topics',
        policyToc1:'Identification and contact',
        policyToc2:'Purpose',
        policyToc3:'Data processed',
        policyToc4:'Manual files',
        policyToc5:'Gallery Backup',
        policyToc6:'Metadata',
        policyToc7:'Discord and token',
        policyToc8:'Local data',
        policyToc9:'Background processing',
        policyToc10:'Encryption',
        policyToc11:'Unencrypted data',
        policyToc12:'External services',
        policyToc13:'Retention and deletion',
        policyToc14:'Android permissions',
        policyToc15:'Analytics and advertising',
        policyToc16:'Security',
        policyToc17:'Rights and choices',
        policyToc18:'Changes',
        policyEyebrow:'Privacy and transparency',
        policyTitle:'Privacy Policy',
        policyLead:'How Organessônium handles data when you use the Android application.',
        policyMetaLabel:'Policy information',
        policyPublicDocument:'Public document',
        policyUpdated:'Updated September 4, 2026',
        policyIntroduction:'This policy describes how Organessônium handles data when you use the Android application. It was prepared from the current behavior of the application source code.',
        policyFooterLabel:'Footer navigation',
        policySection1:`
            <h2><span>01</span> Identification and contact</h2>
            <p>Organessônium is a project published under the public name Matehfields.</p>
            <ul class="policy-contact-list">
                <li><strong>Project owner:</strong> Mateus da Costa</li>
                <li><strong>Privacy contact:</strong> <a href="mailto:matehfields@gmail.com">matehfields@gmail.com</a></li>
            </ul>`,
        policySection2:`
            <h2><span>02</span> Application purpose</h2>
            <p>Organessônium lets users organize, upload, download, view, and synchronize files through a bot and a Discord structure configured by the user. The developer does not provide a proprietary file-storage server. Discord acts as external infrastructure chosen and configured by the user.</p>`,
        policySection3:`
            <h2><span>03</span> Data accessed and processed</h2>
            <p>Depending on the features used, the application may process:</p>
            <ul>
                <li>files and documents manually selected by the user;</li>
                <li>previous file versions retained when the user chooses to replace a file;</li>
                <li>photos and videos from albums selected for Gallery Backup;</li>
                <li>names, MIME types, sizes, dates, and relationships between files and folders;</li>
                <li>image thumbnails and 480p video previews generated by the application;</li>
                <li>technical identifiers for files, folders, messages, threads, channels, forums, chunks, and synchronized devices;</li>
                <li>device name and type used to organize synchronizations;</li>
                <li>Discord bot, server, channel, and forum settings;</li>
                <li>the bot token supplied by the user;</li>
                <li>the state and progress of uploads, downloads, deletions, and recoveries;</li>
                <li>local error logs, which may include an item name or identifier, an error message, and a stack trace.</li>
            </ul>
            <p>The application does not access contacts, SMS, call history, precise location, microphone, or camera through its own permissions.</p>`,
        policySection4:`
            <h2><span>04</span> Manually uploaded files</h2>
            <p>The user selects files through the Android document picker. The picker may grant the application temporary access to the selected item. When necessary, the file is copied to a temporary private area, prepared, encrypted as described in section 10, and sent to the configured Discord. Manual selection does not depend on broad access to the audio, photo, or video library.</p>
            <p>When a file with the same name is found in the destination folder, the user may keep both, skip the new file, or replace the existing one. Replacement preserves the previous version in the history, where these versions can be opened, downloaded, or restored.</p>`,
        policySection5:`
            <h2><span>05</span> Automatic photo and video backup</h2>
            <p>Gallery Backup is optional and starts only after affirmative user action. When enabled, the application may access photos and videos in the selected albums, detect new media, and add it to the upload queue, including through periodic background work subject to Android limitations.</p>
            <p>Before requesting gallery access, the application explains which media will be accessed, that new items may be detected in the background, and that the destination is the Discord configured by the user. Gallery Backup sends nothing while the feature is disabled. The user may pause or disable it and may deny permission without losing manual upload functionality.</p>`,
        policySection6:`
            <h2><span>06</span> Metadata and folder structure</h2>
            <p>To support listing and navigation, Organessônium sends structural information to the Discord metadata channel, such as file or folder name, MIME type, size, dates, identifiers, <code>folderId</code> and <code>parentFolderId</code> relationships, message and thread IDs, chunk and preview references, favorite state, folder color, device type, and encryption descriptors.</p>
            <p>Version history also retains this structural metadata and references to earlier content on Discord. The same readability rules described in section 11 apply; the content of each version keeps its original encryption format.</p>
            <p>Binary indexes called serials also contain structural information about folders and their children. These serials use SHA-256 verification to detect changes or corruption, but they are not currently encrypted.</p>`,
        policySection7:`
            <h2><span>07</span> Discord configuration and token</h2>
            <p>The user supplies a Discord bot token and identifies, or allows the application to locate, the channels and forums used. The token is stored through <code>flutter_secure_storage</code>, which uses secure storage provided by the platform. The token is sent to Discord to authenticate REST calls and, when bot presence is enabled, to authenticate the Discord Gateway connection.</p>
            <p>Channel IDs and names, preferences, and other non-secret settings are stored locally in a SQLite database. Organessônium does not send the token to a server owned by the developer. Like any bot credential, it must be kept secret and revoked in Discord if exposure is suspected.</p>`,
        policySection8:`
            <h2><span>08</span> Data stored locally</h2>
            <p>The application retains, as needed:</p>
            <ul>
                <li>the bot token and custom keys in platform secure storage;</li>
                <li>preferences, IDs, channel names, queues, and indexes in a private SQLite database;</li>
                <li>transfer checkpoints in private JSON files written atomically;</li>
                <li>serials, thumbnails, previews, offline copies, and temporary files in local application directories;</li>
                <li>downloads, exported recovery keys, and some diagnostic logs in public folders selected for or intended for export.</li>
            </ul>
            <p>Logs are size-limited and are not sent automatically to an analytics or crash-reporting service. They may, however, contain file names or IDs and technical error details. The user should review a log before sharing it.</p>`,
        policySection9:`
            <h2><span>09</span> Transfers and background processing</h2>
            <p>Uploads and downloads started by the user may keep a persistent Android notification while work is active. The application saves checkpoints so an interruption is not marked as completion. If Android applies the time limit for a <code>dataSync</code> service, the service ends foreground execution and the non-terminal transfer is marked as recoverable.</p>
            <p>Automatic backup uses Android periodic work and respects the configured backup, media type, network, battery, and pause options. Restarting the device does not indiscriminately start a foreground-service upload.</p>`,
        policySection10:`
            <h2><span>10</span> Encryption</h2>
            <p>For new uploads, Organessônium encrypts the original file bytes, every chunk, image thumbnails, and 480p video-preview chunks before sending them. The current format uses AES-256-GCM, with a new nonce for every payload and authenticated headers. Each file key is derived with HKDF-SHA256 from a master key, the <code>fileId</code>, and a random per-file salt.</p>
            <p>There are two modes:</p>
            <ol>
                <li><strong>Standard:</strong> the master key is derived from a stable identity embedded in the protocol. This mode supports interoperability, but that identity is not a user secret. Therefore, standard mode must not be described as end-to-end, zero-knowledge, or inaccessible to the developer.</li>
                <li><strong>Custom:</strong> the master key is derived from the user's passphrase with Argon2id using a random salt and remains in the device's secure storage. Exported recovery files contain sensitive material and must be protected by the user.</li>
            </ol>
            <p>The application does not send the passphrase or custom master key to Discord. The developer does not operate a custody or recovery service for these keys. Without the passphrase, recovery material, or a copy of the key stored on the device, data in custom mode may become unrecoverable.</p>`,
        policySection11:`
            <h2><span>11</span> Information not encrypted by the application</h2>
            <p>The structural metadata described in section 6 and folder serials are sent as text or in a binary format readable by the bot and Discord infrastructure. This may reveal file names, types, sizes, dates, and organization, even though the bytes of new payloads are encrypted.</p>
            <p>Older entries without an encryption descriptor may remain in the legacy plaintext format. HTTPS/TLS transport encryption is still used for communication with Discord, but it does not replace payload encryption.</p>`,
        policySection12:`
            <h2><span>12</span> External services and sharing</h2>
            <p>Discord receives API requests, metadata, and attachments sent by the bot. It may also receive ordinary connection information, such as the IP address and technical data required to provide the service. Discord's processing is subject to its own terms, policies, retention practices, and security measures.</p>
            <p>When the user chooses to open or share a file with another application, the destination application also processes that content. The public project link on GitHub and the privacy policy may be opened in a browser by user action. Organessônium does not embed Firebase, Analytics, Crashlytics, AdMob, Sentry, or advertising and attribution SDKs.</p>`,
        policySection13:`
            <h2><span>13</span> Retention and deletion</h2>
            <p>Private local data remains while the application is installed or until it is cleared through available functions. Caches and temporary files may be replaced or removed during use. Downloads, exported logs, and recovery files in public storage remain until the user deletes them.</p>
            <p>Previous versions retained when a file is replaced remain on Discord, together with their attachments, previews, and metadata, until the file is deleted. Restoring an earlier version does not delete the others: the outgoing current version also becomes part of the history.</p>
            <p>When the user deletes a file or folder through Organessônium, the application requests deletion of the threads and attachments of the current and all previous versions before removing the corresponding Discord metadata. A folder operation may be queued and resumed after a failure. The item is hidden locally during deletion. Discord may retain temporary copies or backups according to its own policies and obligations.</p>
            <p>Uninstalling Organessônium normally removes the application's private data, but it does not automatically remove:</p>
            <ul>
                <li>files, metadata, channels, or messages already sent to Discord;</li>
                <li>downloads and other files exported to public folders;</li>
                <li>exported recovery keys;</li>
                <li>logs copied to public storage.</li>
            </ul>
            <p>To remove remote data after uninstalling, the user must reinstall and configure the application or manage the Discord server and bot directly.</p>`,
        policySection14:`
            <h2><span>14</span> Android permissions</h2>
            <p>The application may request:</p>
            <ul>
                <li><strong>Internet and network state:</strong> connection to Discord APIs and CDN and enforcement of network restrictions;</li>
                <li><strong>Photos and videos:</strong> only for Gallery Backup after explicit activation;</li>
                <li><strong>Notifications:</strong> display upload/download progress and backup status;</li>
                <li><strong>Foreground synchronization service:</strong> keep transfers started by the user visible and running when permitted by Android;</li>
                <li><strong>Boot completed and wake lock:</strong> safely reschedule periodic work through WorkManager;</li>
                <li><strong>Legacy storage:</strong> limited compatibility with older Android versions.</li>
            </ul>`,
        policySection15:`
            <h2><span>15</span> Analytics, advertising, and sale of data</h2>
            <p>The current code contains no analytics, advertising, attribution tracking, or external crash reporting. The developer does not sell personal data. Using features requested by the user may involve sending data to Discord or to applications chosen by the user. This transmission is necessary to perform the requested functions and does not constitute a sale of data.</p>`,
        policySection16:`
            <h2><span>16</span> Security and limitations</h2>
            <p>Organessônium uses HTTPS/WSS connections, platform secure storage for secrets, authenticated encryption for new payloads, and atomic checkpoint writes. No system is immune to failure. Security also depends on the device, the chosen passphrase and key, protection of the bot token, Discord server permissions, and availability of the external service.</p>`,
        policySection17:`
            <h2><span>17</span> User rights and choices</h2>
            <p>The user may stop using backup, revoke Android permissions, delete files through the application, manage the Discord server directly, clear local data, or uninstall the application. Requests related to the developer or project, questions about this policy, or the exercise of applicable rights should be sent to the privacy contact listed in section 1.</p>`,
        policySection18:`
            <h2><span>18</span> Changes to this policy</h2>
            <p>This policy may be updated when application behavior, external services, or applicable requirements change. The update date at the beginning of the document will be revised, and relevant changes must accompany the published version of the application and public page.</p>`
    }
};

const SITE_THEME_KEY = 'organessonium.site.theme';
const SITE_LANGUAGE_KEY = 'organessonium.site.language';
const ORIGINAL_TEXT = new WeakMap();
const ORIGINAL_HTML = new WeakMap();
const ORIGINAL_ATTRIBUTES = new WeakMap();

function iconMarkup(name, size) {
    if (typeof icon === 'function') return icon(name, size);
    return '';
}

function systemTheme() {
    return window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
}

function systemLanguage() {
    const languages = Array.isArray(navigator.languages) && navigator.languages.length
        ? navigator.languages
        : [navigator.language || 'pt-BR'];
    if (languages.some(language => String(language || '').toLowerCase().startsWith('pt'))) {
        return 'pt-BR';
    }
    for (const language of languages) {
        const normalized = String(language || '').toLowerCase();
        if (normalized.startsWith('en')) return 'en';
    }
    return 'pt-BR';
}

function readPreference(key, allowedValues) {
    try {
        const value = window.localStorage.getItem(key);
        return allowedValues.includes(value) ? value : null;
    } catch (_) {
        return null;
    }
}

function savePreference(key, value) {
    try {
        window.localStorage.setItem(key, value);
    } catch (_) {
        // The current page still keeps the selected preference when storage is unavailable.
    }
}

function applySiteTheme(theme) {
    const safeTheme = theme === 'light' ? 'light' : 'dark';
    document.documentElement.dataset.theme = safeTheme;

    const button = document.getElementById('theme-toggle');
    if (!button) return;
    button.setAttribute('aria-pressed', safeTheme === 'light' ? 'true' : 'false');
    button.innerHTML = iconMarkup(safeTheme === 'light' ? 'light_mode' : 'dark_mode', 17);
}

function translatePage(language) {
    const lang = language === 'en' ? 'en' : 'pt-BR';
    const dict = I18N[lang];
    const page = document.body && document.body.dataset.page;

    document.documentElement.lang = lang;
    document.title = page === 'releases'
        ? dict.releasesDocumentTitle
        : page === 'policy'
            ? dict.policyDocumentTitle
            : dict.documentTitle;

    document.querySelectorAll('[data-i18n]').forEach(el => {
        const key = el.dataset.i18n;
        if (!ORIGINAL_TEXT.has(el)) ORIGINAL_TEXT.set(el, el.textContent);
        el.textContent = dict[key] != null ? dict[key] : ORIGINAL_TEXT.get(el);
    });
    document.querySelectorAll('[data-i18n-html]').forEach(el => {
        const key = el.dataset.i18nHtml;
        if (!ORIGINAL_HTML.has(el)) ORIGINAL_HTML.set(el, el.innerHTML);
        el.innerHTML = dict[key] != null ? dict[key] : ORIGINAL_HTML.get(el);
    });
    document.querySelectorAll('[data-i18n-attr]').forEach(el => {
        let defaults = ORIGINAL_ATTRIBUTES.get(el);
        if (!defaults) {
            defaults = new Map();
            ORIGINAL_ATTRIBUTES.set(el, defaults);
        }
        el.dataset.i18nAttr.split(',').forEach(pair => {
            const [attr, key] = pair.split(':').map(part => part.trim());
            if (!attr || !key) return;
            if (!defaults.has(attr)) defaults.set(attr, el.getAttribute(attr));
            const value = dict[key] != null ? dict[key] : defaults.get(attr);
            if (value == null) {
                el.removeAttribute(attr);
            } else {
                el.setAttribute(attr, value);
            }
        });
    });

    const languageButton = document.getElementById('language-toggle');
    if (languageButton) {
        languageButton.setAttribute('aria-pressed', lang === 'en' ? 'true' : 'false');
        languageButton.setAttribute('aria-label', lang === 'en' ? 'Switch to Portuguese' : 'Alternar para inglês');
        languageButton.title = languageButton.getAttribute('aria-label');
    }

    const themeButton = document.getElementById('theme-toggle');
    if (themeButton) {
        themeButton.setAttribute('aria-label', dict.themeToggle);
        themeButton.title = dict.themeToggle;
    }

    window.dispatchEvent(new Event('site-language-updated'));
}

function initPolicyNavigation() {
    const toc = document.getElementById('policy-toc');
    const documentBody = document.getElementById('policy-document');
    if (!toc || !documentBody) return;

    const links = Array.from(toc.querySelectorAll('a[href^="#"]'));
    const sections = Array.from(documentBody.querySelectorAll('[data-policy-section]'));
    const progress = document.getElementById('policy-reading-progress');
    const linksById = new Map(links.map(link => [link.hash.slice(1), link]));
    let activeId = '';

    function setActive(id) {
        if (!id || id === activeId || !linksById.has(id)) return;
        activeId = id;
        links.forEach(link => {
            const isActive = link.hash === `#${id}`;
            link.classList.toggle('active', isActive);
            if (isActive) {
                link.setAttribute('aria-current', 'location');
            } else {
                link.removeAttribute('aria-current');
            }
        });

        if (window.matchMedia && window.matchMedia('(max-width: 900px)').matches) {
            const activeLink = linksById.get(id);
            const targetLeft = activeLink.offsetLeft - (toc.clientWidth - activeLink.clientWidth) / 2;
            toc.scrollTo({left:Math.max(0, targetLeft), behavior:'smooth'});
        }
    }

    links.forEach(link => {
        link.addEventListener('click', () => setActive(link.hash.slice(1)));
    });

    if ('IntersectionObserver' in window) {
        const visibleSections = new Map();
        const observer = new IntersectionObserver(entries => {
            entries.forEach(entry => {
                if (entry.isIntersecting) {
                    visibleSections.set(entry.target.id, entry.boundingClientRect.top);
                } else {
                    visibleSections.delete(entry.target.id);
                }
            });
            if (visibleSections.size) {
                const nearest = Array.from(visibleSections.entries())
                    .sort((a, b) => Math.abs(a[1]) - Math.abs(b[1]))[0];
                setActive(nearest[0]);
            }
        }, {rootMargin:'-16% 0px -66% 0px', threshold:[0, .1]});
        sections.forEach(section => observer.observe(section));
    }

    function updateReadingPosition() {
        const pageHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight);
        const reachedPageEnd = window.scrollY + window.innerHeight >= pageHeight - 2;
        if (progress) {
            const documentTop = documentBody.getBoundingClientRect().top + window.scrollY;
            const readingStart = documentTop - window.innerHeight * .18;
            const readingEnd = documentTop + documentBody.offsetHeight - window.innerHeight * .82;
            const readableDistance = Math.max(1, readingEnd - readingStart);
            const percentage = reachedPageEnd
                ? 100
                : ((window.scrollY - readingStart) / readableDistance) * 100;
            progress.style.width = `${Math.min(100, Math.max(0, percentage))}%`;
        }
        if (reachedPageEnd && sections.length) {
            setActive(sections[sections.length - 1].id);
        }
    }

    let scheduled = false;
    function schedulePositionUpdate() {
        if (scheduled) return;
        scheduled = true;
        window.requestAnimationFrame(() => {
            scheduled = false;
            updateReadingPosition();
        });
    }

    window.addEventListener('scroll', schedulePositionUpdate, {passive:true});
    window.addEventListener('resize', schedulePositionUpdate);
    window.addEventListener('site-language-updated', schedulePositionUpdate);
    setActive(sections[0] && sections[0].id);
    updateReadingPosition();
}

function initSite() {
    if (typeof initIcons === 'function') initIcons();

    const storedTheme = readPreference(SITE_THEME_KEY, ['light', 'dark']);
    const storedLanguage = readPreference(SITE_LANGUAGE_KEY, ['pt-BR', 'en']);
    applySiteTheme(storedTheme || systemTheme());
    translatePage(storedLanguage || systemLanguage());
    initPolicyNavigation();

    const themeButton = document.getElementById('theme-toggle');
    if (themeButton) {
        themeButton.addEventListener('click', () => {
            const nextTheme = document.documentElement.dataset.theme === 'light' ? 'dark' : 'light';
            savePreference(SITE_THEME_KEY, nextTheme);
            applySiteTheme(nextTheme);
        });
    }

    const languageButton = document.getElementById('language-toggle');
    if (languageButton) {
        languageButton.addEventListener('click', () => {
            const nextLanguage = document.documentElement.lang === 'en' ? 'pt-BR' : 'en';
            savePreference(SITE_LANGUAGE_KEY, nextLanguage);
            translatePage(nextLanguage);
        });
    }

    if (window.matchMedia) {
        const themeQuery = window.matchMedia('(prefers-color-scheme: light)');
        if (typeof themeQuery.addEventListener === 'function') {
            themeQuery.addEventListener('change', () => {
                if (!readPreference(SITE_THEME_KEY, ['light', 'dark'])) applySiteTheme(systemTheme());
            });
        } else if (typeof themeQuery.addListener === 'function') {
            themeQuery.addListener(() => {
                if (!readPreference(SITE_THEME_KEY, ['light', 'dark'])) applySiteTheme(systemTheme());
            });
        }
    }

    window.addEventListener('languagechange', () => {
        if (!readPreference(SITE_LANGUAGE_KEY, ['pt-BR', 'en'])) translatePage(systemLanguage());
    });
}

document.addEventListener('DOMContentLoaded', initSite);
