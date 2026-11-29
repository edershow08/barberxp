# BarberXP v98 — Gincana de Natal (homologação)

Use uma cópia de teste do Supabase com a estrutura vigente do BarberXP, incluindo unidades da v92. Aplique barberxp-natal-v98.sql no ambiente de teste. Para a tela antiga de retenção, mantenha as migrações v95, v96 e v97. Gere o build com node build-pages.mjs e aponte a instalação de teste para o Supabase de teste, sem substituir a produção.

## Conferência antes da publicação

1. Entre como dono, gestor da Castelo, gestor da Belize e barbeiro. Confirme que o dono alterna unidades, cada gestor só vê a sua e o barbeiro vê os próprios resultados e o cofre.
2. Configure desafios Bronze/Prata/Ouro por colaborador. Registre uma venda nova na recepção: deve ficar pendente e não pontuar até outro gestor aprovar. Confira que o maior prêmio atingido por desafio substitui os menores.
3. Confira uma ação aprovada já existente no BarberXP. Ela deve entrar uma única vez. Ao tentar registrar a mesma com referência bx:ID, o sistema deve recusar. Para vendas externas, use uma referência estável da transação; sem identificador compartilhado, o app não pode detectar que dois lançamentos representam a mesma venda.
4. Importe o mesmo CSV duas vezes. A fila não deve duplicar clientes nem apagar contatos. Um CSV com visita mais antiga não deve regredir a última visita. Faça o teste com códigos de cliente da mesma origem.
5. Registre contato e agendamento. Confirme que agendamento não gera recuperação. Envie a comanda concluída e aprove com outro gestor marcando “O atendimento aconteceu”. Só então confirme o status e o valor recuperado.
6. Lance faturamento, base comparável e margem do dia. Confira as faixas do cofre e o rateio somente para elegíveis. No filtro geral de dezembro, confira a estimativa de margem incremental menos prêmios e cofre. Não use os números para pagar prêmios antes de reconciliar e fechar o período.
7. Confira no celular os botões, seletores, aprovação e tempo real de registro. Reabra Retenção, Comissão, Equipe e Produtos para conferir que os fluxos existentes seguem funcionando.

## CSV semanal

Aceita vírgula ou ponto e vírgula, UTF-8, uma unidade por arquivo, código estável do cliente, nome, tipo (assinante/clube ou avulso) e data da visita concluída (DD/MM/AAAA ou AAAA-MM-DD). Se houver coluna Unidade, seu conteúdo deve corresponder ao filtro. O resumo mensal com contagem de visitas não fornece datas e é recusado. Não inclua dados além dos necessários. Exemplo:

Código do cliente;Cliente;Tipo;Data do atendimento
1001;Cliente Exemplo;Assinante;21/11/2026
1002;Outro Cliente;Avulso;23/11/2026

## Valores

Campanha: dezembro de 2026. Cofre inicial combinado Castelo + Belize: 35 mil/500, 40 mil/1.000, 45 mil/1.500. As faixas individuais ficam por definir para cada colaborador na aba Gestão; os exemplos de telas não são metas automaticamente atribuídas. Os dados financeiros são manuais. Não há pagamento automático.
