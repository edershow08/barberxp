# BarberXP v100 — Ocorrências

Use um Supabase de teste com a estrutura atual, incluindo unidades, estados e notificações. Se a v99 já estiver instalada, execute somente **barberxp-ocorrencias-v100.sql**. Se não estiver, aplique primeiro as etapas do guia da versão anterior. Gere o app com `node build-pages.mjs` para a instalação de teste. Após aplicar a migração, use o app atualizado: o formulário da versão anterior deixa de gravar ocorrências.

Em **Equipe → Registrar e consultar ocorrências → Configurar tipos e descontos**, dono e gestor configuram gravidade e valores. O colaborador vê o histórico em **Meu perfil → Minhas ocorrências**. Gestores registram e consultam ocorrências da sua unidade; o dono também pode escolher data e hora. O relatório filtra por período, unidade e colaborador. Nos registros antigos sem unidade gravada, o relatório usa o vínculo atual. Nas novas ocorrências, a unidade é gravada no lançamento.

- A migração importa os valores existentes. Os adicionais iniciam em zero até o gestor definir os novos valores. O histórico anterior permanece como está.
- A vigência começa em **01/12/2026, à meia-noite em São Paulo**, pela data da ocorrência. Lançamentos retroativos anteriores usam os valores antigos capturados na migração; não entram na reincidência.
- Cálculo: desconto base mais o adicional multiplicado pelo número de ocorrências anteriores ativas do mesmo tipo nos últimos 90 dias, a partir da vigência. Editar regras ou desfazer não recalcula outros lançamentos.
- Na v100, o saldo não fica negativo e o estorno devolve o valor efetivamente debitado, uma única vez. Nos registros antigos sem o débito efetivo gravado, o estorno mantém o comportamento anterior e usa o valor registrado no histórico.
- O aviso é salvo no sino junto com o lançamento, trazendo tipo, motivo e desconto aplicado. O push depende da integração existente e deve ser validado no aparelho.

## Conferência antes da publicação

1. Em teste, confira a lista migrada. Altere gravidade, valores base e adicionais. Use duas ocorrências do mesmo tipo já dentro da vigência para conferir a progressão e um tipo diferente para conferir que não há mistura.
2. Tente aplicar com um gestor um registro para outra unidade. A solicitação deve falhar. Teste data retroativa anterior à vigência com o dono e verifique que ela usa a regra antiga.
3. Use saldo abaixo da penalidade. Confira que o aviso exibe o débito efetivo; desfazer devolve apenas esse valor. Tente desfazer outra vez e confira que nada é somado. Confira se uma ocorrência desfeita deixa de contar para novas reincidências.
4. Compare registros anteriores e posteriores. Filtre o relatório por unidade e pessoa. Confirme que um colaborador vê só seu histórico, confira o aviso no sino e valide o push em aparelho cadastrado.
5. No celular e no notebook, abra a área de ocorrências e mude o colaborador, a data e o tipo durante a sincronização. Confira que a tela permanece aberta e que o formulário mantém o que você escolheu. Reabra Captação, Gincana, Produtos e Aprovações.
