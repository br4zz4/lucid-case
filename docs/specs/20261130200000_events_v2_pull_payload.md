---
title: lucid-case 2.0 — eventos gravados sob demanda, payload pedido pelo subscriber e emits
status: done
created: 2026-11-30
updated: 2026-11-30
owner: "@oporpino"
certainty: high
---

# lucid-case 2.0 — eventos gravados sob demanda, payload pedido pelo subscriber e `emits`

> **TLDR**: um Command só grava evento quando há subscriber para ele; o payload gravado é a união dos `attributes` que os subscribers declaram, tirada do resultado (sem `input`); chave sensível só viaja por `emits ..., payload:` explícito; `emits` declara fatos nomeados por desfecho ou step; saem `event_payload`, `events :enabled|:disabled` e `config.events.recording`. Versão `v2.0.0`, com generator de upgrade do outbox.

Repos tocados:

- `br4zz4/lucid-case` (este repo): PRs 1 a 6.
- `br4zz4/lucid-backoffice` (`~/workspace/br4zz4/lucid-backoffice`): PR 7.
- A migração do luneta é a spec `brazza.tech/lunetamagica/docs/specs/20261130200100_lucid_case_2_events.md`, que depende desta.

Decisões tomadas em grilling com o usuário em 2026-11-30 (Q1 a Q13 da conversa de origem).

# what

Como autor de cases e subscribers com lucid-case, quero que um evento seja gravado só quando alguém o ouve, com exatamente os dados que o subscriber diz que usa, para não copiar `input` e segredos para o outbox, não quebrar por valor que não serializa e não precisar lembrar de marcar o que não publica.

## Desenho

### `subscribe <ClassName>` (caminho padrão)

```ruby
class Organization::Create < Lucid::Case::Command
  act { success(resource: organization, set_password_url: url) }
end

class SubdomainProvisioning::OnOrganizationCreated < Lucid::Case::Subscriber
  subscribe Organization::Create
  attributes :resource

  act { ... resource ... }
end
```

- O Command grava o Case event só se `Registry.matching` achar ao menos um subscriber para o nome, o tipo do resultado e o sucesso daquele desfecho. Sem subscriber, nada é gravado.
- **Payload por desfecho:** a união dos `attributes` dos subscribers que casam com aquele desfecho, tirada do `result.content`. O `input` nunca vai.
- Cada subscriber recebe só os próprios atributos.
- **Atributo pedido que o resultado não tem:** levanta `MissingEventPayload` na gravação, no teste do emissor.
- **Atributo pedido que casa com `filter_parameters` do app** (`Configuration#parameter_filter`): levanta `SensitivePayload`. O dado só viaja por `emits` com `payload:` explícito.
- `subscribe Classe, step: :nome` segue as mesmas regras sobre o conteúdo do step.

### `emits` (fato nomeado)

```ruby
emits :organization_created, on: :success, payload: %i[resource]
emits :enrollment_refused, on: :class_full, payload: ->(result) { { student_id: student_id } }
emits :schema_provisioned, after: :provision_schema, payload: %i[organization]
```

- `on:` recebe `:success`, `:failure`, `:any` ou tipos de falha. `after:` recebe o nome de um step, e o evento dispara no `continue` dele. Um dos dois é obrigatório, e um step inexistente levanta `InvalidSubscription` no load da classe.
- `payload:` é uma lista de chaves do resultado (ou do conteúdo acumulado até o step) ou um bloco executado no case, que recebe o result. É explícito, então não passa pela checagem de sensível.
- **Chave da lista ausente no resultado:** `MissingEventPayload` na gravação.
- Grava só com subscriber (`subscribe :organization_created`).
- **Boot (`Events::Loader.prepare!`):** para `payload:` em lista, cada `attribute` dos subscribers desse nome precisa estar na lista, senão `InvalidSubscription`. Com bloco, a checagem fica para a gravação.

### `emit(:fato, **dados)` no corpo

- Continua para fato condicional no meio do `act`, no padrão `validate`/`validates`. Grava só com subscriber.
- O payload é a união dos `attributes` pedidos, tirada de `dados`. Atributo ausente levanta `MissingEventPayload`. Não há checagem de sensível, porque o emissor declara.

### Subscriber

- O subscriber continua recebendo `event:`. Os demais `attributes` são preenchidos de `event.payload`.
- **Atributo obrigatório:** o padrão é obrigatório, e `default:` o torna opcional. Ausente na entrega, levanta `MissingEventPayload`, o que causa retry e vai ao error tracker.
- **`validates` que falha no subscriber:** levanta `InvalidEventPayload` em vez de devolver `failure`.
- **Bloco (`Lucid::Case.subscribe(..., as:) { |event| }`):** declara as chaves com `attributes: %i[...]` e lê `event.payload`.

### Evento entregue

- `Lucid::Case::Event` tem `payload`. `content` e `input` saem.
- `to_h`/`from_h` e a coluna do outbox (`payload` json) guardam só o payload.
- `TestHelpers` (`assert_event`, `assert_no_event`) e matchers RSpec trocam `content:`/`input:` por `payload:`.
- `capture_events` grava os eventos que têm subscriber, com o payload calculado.

### Observers (inalterados)

- Continuam recebendo, em processo e dentro da transação, todo case e todo desfecho, independentemente de haver subscriber.
- O objeto recebido mantém `input` e `content` completos, sem serializar.
- A trilha do lucid-backoffice (`records_in(event.input) + records_in(event.content)`) e loggers continuam funcionando sem mudança.

### Removido

- `event_payload`, `events :enabled|:disabled`, `config.events.recording` e `Event#content`/`#input` do evento entregue.

### Upgrade

- `rails g lucid:case:upgrade` gera uma migration que reescreve as linhas pendentes do formato 1.x (`payload = [input, content]`) para o 2.0 (`payload = content`) e apaga as entregues.
- O template do `rails g lucid:case:events` perde a linha de `recording`.

### Mensagens de erro

Toda mensagem diz o subscriber, a chave e o que declarar. Exemplo de `SensitivePayload`:

> "`Account::OnUserInvited` pede `:reset_token`, que casa com `filter_parameters` (`token`) e não é publicado pelo Case event de `User::Invite`. Prefira pedir um id e buscar o dado no subscriber. Se o dado precisar viajar, declare em `User::Invite`: `emits :user_invited, on: :success, payload: %i[reset_token]` e assine `subscribe :user_invited`."

## out of scope

- Payload por subscriber (uma linha por subscriber): descartado, porque não protege o banco e complica relay e cursores.
- Filtro mascarando valores (`[FILTERED]`) no payload: descartado, porque vira bug silencioso no subscriber.
- Liberação inline `success(..., sensitive: ...)` e `emits_sensitive`: descartados, porque o `emits payload:` cobre o caso.
- Migrar apps consumidores (spec do luneta).
- Mudar observers, `stale_on`, transportes, deduplicação ou entrega ordenada além da troca `content` → `payload`.

## acceptance criteria

    Cenário: grava só com subscriber
      Dado um Command sem nenhum subscriber registrado
      Quando ele é chamado com sucesso
      Então nenhuma linha é gravada no outbox e nenhum observer deixa de ser chamado

    Cenário: payload é a união dos atributos pedidos
      Dado Organization::Create devolvendo resource e set_password_url
      E dois subscribers da classe, um com attributes :resource e outro com attributes :resource, :extra
      Quando o case tem sucesso
      Então o evento grava só resource e extra, nunca set_password_url nem o input

    Cenário alternativo: atributo pedido ausente no resultado
      Dado um subscriber da classe com attributes :organization
      E o case devolve só resource
      Quando o case tem sucesso
      Então levanta Lucid::Case::Error::MissingEventPayload citando o subscriber, :organization e as chaves devolvidas

    Cenário alternativo: chave sensível pedida pelo subscribe ClassName
      Dado um subscriber da classe com attributes :set_password_url
      Quando o case tem sucesso
      Então levanta Lucid::Case::Error::SensitivePayload com a orientação de pedir um id ou declarar emits com payload

    Cenário: payload por desfecho
      Dado um subscriber on: :success com attributes :enrollment e outro on: :class_full com attributes :errors
      Quando o case falha com class_full
      Então o evento grava só errors e só o segundo subscriber é entregue

    Cenário: emits on: com payload explícito
      Dado emits :organization_created, on: :success, payload: %i[set_password_url] e um subscriber de :organization_created com attributes :set_password_url
      Quando o case tem sucesso
      Então o evento organization_created grava set_password_url, sem SensitivePayload

    Cenário: emits after: step
      Dado emits :schema_provisioned, after: :provision_schema
      Quando o step provision_schema dá continue e um step seguinte falha num case transacional
      Então o evento é desfeito com a transação; com transaction :disabled ele fica gravado

    Cenário alternativo: boot com payload em lista incompatível
      Dado emits :x, on: :success, payload: %i[a] e um subscriber de :x com attributes :b
      Quando a app carrega (Events::Loader)
      Então levanta InvalidSubscription citando :b e a lista declarada

    Cenário: emit no corpo
      Dado emit(:limit_reached, customer_id: 1, secret_note: "x") e um subscriber de :limit_reached com attributes :customer_id
      Quando o case roda
      Então o evento grava só customer_id

    Cenário: subscriber recebe atributos
      Dado um evento entregue com payload { resource: <GlobalID> }
      Quando o subscriber roda
      Então resource é o registro recarregado e event.payload está disponível

    Cenário alternativo: atributo ausente na entrega
      Dado um evento pendente sem a chave que o subscriber pede e sem default:
      Quando é entregue
      Então levanta MissingEventPayload e a entrega é refeita

    Cenário alternativo: validates no subscriber
      Dado um subscriber com validates :resource, presence: true e payload com resource nil
      Quando é entregue
      Então levanta InvalidEventPayload em vez de devolver failure

    Cenário: observers inalterados
      Dado um observer registrado e nenhum subscriber
      Quando um Command roda
      Então o observer recebe input e content completos, dentro da transação

    Cenário: upgrade do outbox
      Dado linhas 1.x pendentes e entregues em lucid_case_events
      Quando rodo a migration gerada por rails g lucid:case:upgrade
      Então as pendentes ficam com payload = content antigo e as entregues são apagadas

    Cenário: backoffice na 2.0
      Dado o lucid-backoffice com lucid-case v2.0.0 no Gemfile de teste
      Quando rodo a suíte
      Então a trilha de atividade continua registrando os registros de input e content

Plataforma: a gem roda no CI em ubuntu (Ruby 3.2 e 3.4) e macos (3.4); nada depende do host.

# why

Hoje (1.x), com `recording = :enabled`, todo Command copia o `input` e o resultado para uma tabela compartilhada, inclusive dados pessoais e segredos. A gravação quebra o case com `UnserializableEvent` quando um valor não serializa. O luneta precisou desligar a gravação global e marcar caso a caso (`events :enabled` + `event_payload`), o que obriga a lembrar, e o bloco de `event_payload` ainda roda nas falhas (issue br4zz4/lucid-case#22). Gravar sob demanda, com o que o subscriber pede, deixa o padrão seguro sem ninguém lembrar de nada.

# how

PRs empilhados no `br4zz4/lucid-case` (`integration: pr`, CI `bundle exec rake test` em 3 jobs). A gem só é publicada no último PR (tag), então os intermediários só precisam da suíte verde. Sem feature flag: é uma major de biblioteca, e o consumidor escolhe o tag. Sem telas.

## PR 1 — evento com `payload` e observer com input e content (branch `feat/v2-1-event-payload`, base `main`)
**Entrega:** `Event` com `payload` no lugar de `content`/`input` para eventos gravados e entregues. `Record`/`OutboxStore`/`InlineStore`/`Serializer` guardam só o payload. `Observation` passa a receber um objeto com `name`, `type`, `success?`, `context`, `input` e `content` em processo. `TestHelpers` e matchers com `payload:`.
**Arquivos:** `lib/lucid/case/event.rb`, `lib/lucid/case/events/record.rb`, `lib/lucid/case/events/outbox_store.rb`, `lib/lucid/case/events/inline_store.rb`, `lib/lucid/case/events/serializer.rb`, `lib/lucid/case/events/observation.rb`, `lib/lucid/case/test_helpers.rb`, `lib/lucid/case/rspec.rb` — testes em `test/lucid/case/event_test.rb`, `test/lucid/case/events/**`, `test/lucid/case/test_helpers_test.rb`, `test/lucid/case/rspec_matcher_test.rb` (tester).
**Pronto:** a suíte verde, com o payload igual ao conteúdo de hoje.
**Valida:** `bundle exec rake test`.

## PR 2 — gravação sob demanda e payload pedido (branch `feat/v2-2-pull-payload`, base `feat/v2-1-event-payload`)
**Entrega:**
- Em `lucid_record_case_event` e `lucid_record_step_event`, grava só se houver subscriber que case (`Registry.matching`).
- O payload é a união dos `payload_attributes` das subscriptions casadas, tirada do conteúdo.
- `MissingEventPayload` e `SensitivePayload` com as mensagens do desenho.
- Saem `events`, `event_payload`, `events_recording?` e `config.events.recording`.
- `Subscription` passa a expor os atributos pedidos: os da classe Subscriber (exceto `:event`) ou o `attributes:` da subscription de bloco.

**Arquivos:** `lib/lucid/case/events.rb`, `lib/lucid/case/events/registry.rb`, `lib/lucid/case/events/subscription.rb`, `lib/lucid/case/events/subscribing.rb`, `lib/lucid/case/events/configuration.rb`, `lib/lucid/case/errors.rb` — testes (tester).
**Pronto:** suíte verde.
**Valida:** `bundle exec rake test`.

## PR 3 — subscriber com atributos do payload (branch `feat/v2-3-subscriber-attributes`, base `feat/v2-2-pull-payload`)
**Entrega:** `Subscriber` preenche os `attributes` declarados a partir de `event.payload` antes das validações. Atributo ausente sem `default:` levanta `MissingEventPayload`. `validates` que falha levanta `InvalidEventPayload`.
**Arquivos:** `lib/lucid/case/subscriber.rb`, `lib/lucid/case/attributes.rb`, `lib/lucid/case/validations.rb`, `lib/lucid/case/events/delivery_job.rb`, `lib/lucid/case/events/ordered_delivery_job.rb`, `lib/lucid/case/errors.rb` — testes (tester).
**Pronto:** suíte verde.
**Valida:** `bundle exec rake test`.

## PR 4 — `emits` e `emit` com payload pedido (branch `feat/v2-4-emits`, base `feat/v2-3-subscriber-attributes`)
**Entrega:**
- Macro `emits(name, on:|after:, payload:)` num módulo novo, disparando após o resultado (`on:`) ou no `continue` do step (`after:`).
- `emit(:fato, **dados)` com payload pedido.
- Checagem no boot em `Events::Loader.prepare!`, que levanta `InvalidSubscription`.

**Arquivos:** `lib/lucid/case/events/emitting.rb` (novo), `lib/lucid/case/events.rb`, `lib/lucid/case/stepped.rb`, `lib/lucid/case/events/loader.rb`, `lib/lucid/case/railtie.rb`, `lib/lucid/case.rb` — testes (tester).
**Pronto:** suíte verde.
**Valida:** `bundle exec rake test`.

## PR 5 — generators (branch `feat/v2-5-upgrade-generator`, base `feat/v2-4-emits`)
**Entrega:**
- `rails g lucid:case:upgrade` gera a migration de normalização (pendentes `payload = payload[1]`, entregues apagadas, respeitando `config.events.table_name`).
- O template de `lucid:case:events` perde `recording`.

**Arquivos:** `lib/generators/lucid/case/upgrade/upgrade_generator.rb`, `lib/generators/lucid/case/upgrade/templates/upgrade_lucid_case_events.rb.tt`, `lib/generators/lucid/case/events/templates/lucid_case_events.rb.tt` — testes em `test/generators/**` (tester).
**Pronto:** suíte verde.
**Valida:** `bundle exec rake test`.

## PR 6 — docs e release 2.0.0 (branch `feat/v2-6-release`, base `feat/v2-5-upgrade-generator`)
**Entrega:**
- `docs/events.md` reescrito para o desenho.
- Atualizados `docs/commands.md`, `docs/testing.md`, `docs/errors.md` (`MissingEventPayload`, `SensitivePayload`, `InvalidEventPayload`), `docs/configuration.md`, `docs/CONTEXT.md` (termo **Payload**) e `README.md`.
- `CHANGELOG.md` com a seção 2.0.0 e o guia "Upgrading from 1.x". `version.rb` em `2.0.0` e teste de versão.
- Após o merge em ordem: tag `v2.0.0`.

**Arquivos:** `lib/lucid/case/version.rb`, docs e `CHANGELOG.md`.
**Pronto:** suíte verde e tag publicada.
**Valida:** `bundle exec rake test`; `git ls-remote --tags origin v2.0.0`.

## PR 7 — lucid-backoffice na 2.0 (repo `br4zz4/lucid-backoffice`, branch `chore/lucid-case-2`, base `main`, depois da tag)
**Entrega:**
- Gemfile de teste com `lucid-case` `v2.0.0`, suíte verde, observer sem mudança.
- Se algum teste usar `content:`/`input:` de evento gravado, o tester ajusta.
- `CHANGELOG.md` com nota "compatível com lucid-case 2.0" e release `v0.6.2`.

**Arquivos:** `Gemfile`, `CHANGELOG.md`, `lib/lucid/backoffice/version.rb`.
**Valida:** `bundle exec rake test`; `git ls-remote --tags origin v0.6.2`.

## SEQUENCE
1. PR 1 → 2 → 3 → 4 → 5 → 6 (empilhados no lucid-case, merge nessa ordem), tag `v2.0.0`.
2. PR 7 (lucid-backoffice) depois da tag.
3. Spec do luneta (`20261130200100_lucid_case_2_events.md`) depois do PR 7.

# definition of done

- [x] Todo cenário de "acceptance criteria" foi validado (automatizado ou verificado com comando exato)
- [x] Testes automáticos passando: `bundle exec rake test` verde em cada PR e CI verde (3 jobs)
- [x] Toda task do "how" executada
- [x] Documentação atualizada (`docs/events.md`, `docs/commands.md`, `docs/testing.md`, `docs/errors.md`, `docs/configuration.md`, `docs/CONTEXT.md`, `README.md`, `CHANGELOG.md`)
- [x] Staging: `staging: none` (gem)
- [x] Banner `FINISHED` impresso como última saída (`br4zz4:finish`, Step 7), só com todos os itens acima marcados
- [x] Cada PR da sequência validado isoladamente (suíte verde sem os PRs seguintes)
- [x] Último PR publica `v2.0.0`
- [x] Testes: sem subscriber nada é gravado; payload = união por desfecho; `input` nunca gravado
- [x] Testes: `MissingEventPayload` (gravação e entrega), `SensitivePayload`, `InvalidEventPayload`, `InvalidSubscription` no boot
- [x] Testes: `emits on:`, `emits after:` (com e sem transação), `emit` no corpo, subscriber de bloco com `attributes:`
- [x] Testes: observer recebe `input` e `content` completos sem subscriber
- [x] Testes: migration do `lucid:case:upgrade` normaliza pendentes e apaga entregues
- [x] `grep -rn "event_payload\|events_recording\|config.events.recording" lib docs` vazio
- [x] lucid-backoffice `v0.6.2` com suíte verde na 2.0


## Evidência

- **PRs mergeados (lucid-case):** #24 (núcleo da 2.0) e #25 (`v2.0.1`). A suíte tem 877 testes verdes e o CI passou nos 3 jobs (ubuntu 3.2 e 3.4, macos 3.4). Tags `v2.0.0` e `v2.0.1` publicadas (`git ls-remote --tags origin`).
- **lucid-backoffice:** PR #64 mergeado, tag `v0.6.2`, 1212 testes verdes na lucid-case 2.0.1; o observer da trilha de atividade ficou sem mudança.
- **Desvios decididos na execução:**
  - Os PRs 1 a 5 da spec foram juntados num PR só (#24): `Event`, gravação, subscriber, `emits` e generator são interligados e nenhuma fatia passa sozinha. O PR 6 (docs e versão) entrou no mesmo PR.
  - `v2.0.1`: o payload do evento lido do outbox é desserializado na primeira leitura (dentro do `around_delivery`). Na 2.0.0 os GlobalIDs eram localizados fora dele, e num app com um schema por tenant o evento de um registro do tenant seria descartado.
  - Durante captura (`TestHelpers`) um Command grava mesmo sem subscriber, com payload vazio.
  - O generator `upgrade` usa o método `create_upgrade_migration` (o nome `create_migration` colide com o do Rails).
- **Greps:** `event_payload|events_recording|config.events.recording` em `lib` e `docs` (fora de `docs/specs`): 0.
- **Issues:** lucid-case#22 fechada (obsoleta na 2.0); #21 (`validates_record`) segue aberta.

## documentation

- `docs/events.md`, `docs/commands.md`, `docs/testing.md`, `docs/errors.md`, `docs/configuration.md`, `docs/CONTEXT.md`, `README.md`, `CHANGELOG.md` (PR 6).
- lucid-backoffice: `CHANGELOG.md` (PR 7).
