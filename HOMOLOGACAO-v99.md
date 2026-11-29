# BarberXP v99 — Captação e campanhas comerciais

Esta atualização complementa a v98. Em um Supabase de teste com a estrutura do BarberXP, mantenha as migrações já instaladas e execute apenas **barberxp-campanhas-v99.sql**. Se a v98 ainda não foi aplicada nesse ambiente, use primeiro o guia HOMOLOGACAO-v98.md. Gere o app com `node build-pages.mjs` e configure a instalação de teste para o projeto Supabase de teste. Não execute o SQL no projeto de produção para fazer a primeira conferência.

No app, abra **Captação**. O dono configura campanhas e investimentos; gestores acompanham sua unidade (inclusive o estoque distribuído nela), registram resultados e lançam a distribuição semanal. A equipe registra código do cliente e origem, e acompanha o próprio histórico. A aprovação usa a fila existente. O marketing fica separado e não gera pontos pessoais. Os filtros usam a data da captação no horário de São Paulo. Os totais globais da campanha usam seu investimento inteiro, sem misturar com filtros parciais.

O primeiro corte de R$ 24,99 começa sem datas informadas. Defina início e fim quando confirmar as datas. O cadastro inicial usa Castelo e Belize (ou Unidade 1 e Unidade 2 se ainda não foram renomeadas). Confira os dois adesivos e o total de R$ 230 antes de usar o painel. O valor do corte no nome da campanha não é faturamento presumido.

## CSV para cruzamento

Use um arquivo por unidade, com código estável do cliente, data e resultado comercial explícito, como neste exemplo:

```csv
Código do cliente;Data do resultado;Faturamento acumulado;Nova assinatura
00123;2026-11-28;24,99;Não
00456;2026-11-28;89,99;Sim
```

Um valor em branco mantém o campo anteriormente informado. O valor informado é acumulado por cliente e substitui o anterior. Repetir a mesma importação não soma vendas novamente. Relatórios sem código ou sem desfecho comercial não demonstram faturamento ou conversão. Registros antigos sem código preservam os pontos e aparecem no histórico identificado como tal; não são conciliados automaticamente. É preciso usar o mesmo código no app e no arquivo.

## Teste de ponta a ponta

1. Como dono, confirme Castelo e Belize, R$ 230 de investimento e 1.000 panfletos. Salve a distribuição de uma segunda-feira e confira o saldo. Tente ultrapassar o estoque.
2. Como colaborador, registre uma captação e tente repetir o código com outra conta ou unidade. Deve haver um único lançamento pendente ou aprovado. Na aprovação, confira crédito único de 7 pontos e 20 XP; na captação de marketing, zero crédito pessoal.
3. Confirme que cada gestor vê sua unidade e o barbeiro vê o próprio histórico. Confira o histórico antigo e os filtros de período, unidade e colaborador.
4. Em uma unidade, importe um CSV com código correspondente e outro sem correspondência. Confira os dois contadores. Importe de novo: os valores não devem dobrar. Confira a taxa somente entre captações com resultado informado e o retorno bruto antes dos custos de atendimento.
5. No celular, confira o formulário e a aprovação. Reabra Gincana, Retenção, Equipe e Produtos para confirmar os fluxos existentes. Só publique após esses testes no Supabase.
