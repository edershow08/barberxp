# BarberXP v101 — Tela inicial e navegação

Atualização do aplicativo sobre a v100. Não há SQL novo nem necessidade de repetir migrações já aplicadas. Se a instalação ainda não estiver na v100, siga os guias anteriores para preparar o banco primeiro. Gere o pacote Pages com `node build-pages.mjs` e teste antes de publicar.

- Barbeiro: pontos, XP, atalhos para registro, ranking e loja, e seus desafios de Natal no início.
- Recepção/gestão: o perfil de Operação existente mostra atalhos para vendas, captação e oportunidades, seus lançamentos da gincana e contatos da unidade. A operação detalhada continua abaixo.
- Dono: aprovações, equipe, captação, retenção, cofre e resumo da gincana. As telas completas permanecem disponíveis.
- Mais ferramentas: atalhos secundários agrupados, preservando acesso às páginas.

A tela inicial abre sem aguardar a gincana. Consultas idênticas da campanha são reutilizadas por até 45 segundos e invalidadas após alteração pela própria gincana. Atualizações de metas e temporadas reaproveitam chamadas em andamento e evitam consultas consecutivas em segundo plano. O ritmo da equipe continua atualizando na tela Equipe.

Antes de publicar, teste no celular e notebook com barbeiro, recepção/gestão de Castelo e Belize, e dono. Abra a tela inicial em conexão lenta; confira que os atalhos respondem enquanto a gincana carrega, que os dados correspondem à conta e unidade e que abrir a ferramenta completa continua funcionando. Compare as requisições e o tempo de navegação com a v100 no mesmo aparelho e conexão. Teste registro, aprovação, captação, retenção, comissão, ranking, temporadas e ocorrências.
