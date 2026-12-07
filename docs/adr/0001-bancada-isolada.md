# ADR 0001. Bancada isolada e CI de Android

**Contexto.** O Android de teste pode conter a instalação de uso diário e suas chaves. A regressão precisa exercitar o shell, o tema e as integrações nativas com dados de exemplo.

**Decisão.** Compilar a bancada com o sufixo `.stage00`, verificar o identificador do APK antes de instalar e usar fixtures ou HTTP mockado. O workflow valida dependências travadas, análise, testes e o APK debug do ponto de entrada normal. Fixar a revisão do Flutter e as ações externas por SHA. O APK assinado continua a ser gerado em ambiente de release separado.

**Consequência.** A bancada preserva a instalação de uso diário. Integração no aparelho, comparação em Profile e assinatura release são verificações do operador. O relatório de dependências do CI é inventário de versões. [Orientação de segurança do GitHub Actions](https://docs.github.com/en/actions/reference/security/secure-use).
