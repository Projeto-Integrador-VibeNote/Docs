# Notefy — material para a apresentação

Base para montar os slides. Está em ordem de apresentação, com **o que colocar no slide**
(curto) e **o que falar** (mais solto). Nada aqui exige conhecimento técnico prévio da turma;
os termos difíceis têm explicação simples e há um glossário no fim.

> Tudo que está neste documento foi conferido no projeto rodando. O que **não** foi
> testado ou ainda **não existe** está marcado, para você não prometer na apresentação
> algo que não funciona.

---

## 1. O projeto em uma frase

**O Notefy transforma uma música (MP3 ou WAV) em partitura digital (MIDI)**: o usuário envia
o áudio, escolhe o que quer extrair (piano, voz, guitarra…) e recebe um arquivo com as notas
que foram tocadas, que pode abrir em programas de música.

Para quem serve: quem quer tirar uma música "de ouvido" sem saber ler partitura, estudar um
arranjo, ou levar a melodia para um programa de edição musical.

**O que é MIDI, para a turma:** não é som, é uma lista de instruções ("tocar a nota Sol, agora,
por meio segundo, com força média"). Qualquer instrumento virtual consegue tocar essa lista.

---

## 2. Roteiro sugerido (12 slides, ~10–12 min)

### Slide 1 — Título
- **Notefy**: do áudio ao MIDI
- Nome do grupo, disciplina, data

### Slide 2 — O problema
- Tirar uma música de ouvido é difícil e demorado
- Em uma música, vários instrumentos tocam ao mesmo tempo, misturados num arquivo só
- Software que converte áudio em notas costuma funcionar mal com a mistura

**Fala:** "Um MP3 é uma sopa: voz, bateria, baixo e piano já misturados. Pedir para um programa
anotar só o piano dessa sopa dá resultado ruim. Então fazemos em duas etapas."

### Slide 3 — A ideia: duas etapas
1. **Separar** os instrumentos (tirar a voz, isolar o que importa)
2. **Transcrever** o instrumento isolado em notas (MIDI)

**Fala:** "É como primeiro separar os ingredientes e só depois montar o prato."

### Slide 4 — Demonstração do produto (print ou vídeo curto)
- Tela inicial: enviar áudio + escolher o que extrair
- Tela de resultado: baixar o MIDI e abrir o player (notas sobre um teclado)

**Fala:** use os exemplos prontos do histórico (ver seção 8). O processamento real leva
8 a 20 minutos, então não dá para esperar ao vivo.

### Slide 5 — Visão geral da arquitetura (o diagrama principal)
- Mostrar o diagrama da seção 3 (esse é o slide mais importante)
- Destacar: **cada peça faz uma coisa só**

### Slide 6 — Por que "microsserviços"?
- Em vez de **um programa gigante**, **vários programas pequenos** que conversam entre si
- Cada um usa a linguagem e as ferramentas certas para o seu trabalho
- Se um quebra ou fica lento, os outros continuam de pé
- Dá para evoluir uma peça sem mexer nas outras

**Analogia (restaurante):** o **garçom** recebe o pedido (API), a **comanda** vai para a
**fila da cozinha**, uma **estação separa os ingredientes**, outra **monta o prato**, e o
**estoque** é compartilhado. O **gerente** é quem sabe a ordem das etapas.

### Slide 7 — As peças, uma a uma
Tabela da seção 4 (nome, o que faz, tecnologia).

### Slide 8 — Como um pedido anda (fluxo)
Diagrama de sequência da seção 3, em 6 passos curtos.

### Slide 9 — Tecnologias
Tabela da seção 5, agrupada por camada. Não precisa explicar todas: destaque 1 ou 2 por camada.

### Slide 10 — Decisões de arquitetura (3 ideias fortes)
Da seção 6. Escolha as 3 que você consegue explicar melhor.

### Slide 11 — Desafios que enfrentamos
Da seção 7. É o slide que mostra que o grupo **resolveu problemas reais**.

### Slide 12 — Limitações e próximos passos
Da seção 9. Ser honesto aqui costuma render bem com professor.

---

## 3. Diagramas

### Arquitetura (slide 5)

```mermaid
flowchart LR
    U["Usuário<br/>(navegador)"] --> F["Frontend<br/>React"]
    F -->|"envia áudio<br/>consulta resultado"| API["API central<br/>Go<br/>(o gerente)"]

    API <--> R[("Redis<br/>filas de pedidos<br/>e estado")]
    API <--> M[("MinIO<br/>armazém de arquivos<br/>áudio, trilhas, MIDI")]

    R -->|"pedido de separação"| S["Separador<br/>Python"]
    S -->|"processa na GPU<br/>em nuvem"| MOD["Modal.com"]
    S --> M

    R -->|"pedido de transcrição"| T["Transcritor<br/>Python + IA"]
    T --> M
```

Versão simples para colar direto no slide, se o Mermaid não renderizar:

```
 Navegador ──► Frontend ──► API central (Go) ──► Fila (Redis) ──► Separador ──► Transcritor
                                  │                                   │             │
                                  └───────────── Armazém de arquivos (MinIO) ◄───────┘
                                                                      │
                                                          GPU na nuvem (Modal)
```

### Caminho de um pedido (slide 8)

```mermaid
sequenceDiagram
    participant U as Usuário
    participant A as API central (Go)
    participant S as Separador
    participant T as Transcritor

    U->>A: 1. envia o áudio e escolhe "piano"
    A->>A: 2. guarda o arquivo e cria o pedido
    A->>S: 3. coloca na fila de separação
    S->>S: 4. isola o instrumento (GPU em nuvem)
    S-->>A: 5. avisa "separei"
    A->>T: 6. coloca na fila de transcrição
    T->>T: 7. transforma o som em notas
    T-->>A: 8. avisa "terminei"
    U->>A: 9. pergunta "já acabou?" (a cada ~7 s)
    A-->>U: 10. link para baixar o MIDI
```

**Frase-chave do slide:** "**Os serviços não conversam entre si. Quem decide a próxima etapa
é sempre a API central.**" (explicado na seção 6)

---

## 4. As peças (slide 7)

| Peça | O que faz (em português claro) | Tecnologia |
|---|---|---|
| **Frontend** | A tela que o usuário vê: envia o áudio, mostra o andamento, toca e baixa o MIDI | React + TypeScript |
| **API central** (`core-api`) | Recebe os pedidos, guarda o estado de cada um e **decide qual é o próximo passo**. É o "gerente" | Go |
| **Separador** (`Stem-Sep-Service`) | Prepara o áudio e **separa os instrumentos** (voz, piano, etc.) | Python |
| **Transcritor** (`transcription-service`) | Ouve o instrumento isolado e **escreve as notas** (gera o MIDI) | Python + inteligência artificial |
| **Fila** | "Caixa de pedidos" onde os serviços deixam e pegam tarefas; também guarda o estado dos pedidos | Redis |
| **Armazém** | Guarda os arquivos (áudio, instrumentos separados, MIDI) para todos os serviços | MinIO |
| **GPU em nuvem** | Faz o trabalho pesado de separação, que seria lento no notebook | Modal.com |

**Tudo roda junto com um comando** (`docker compose up`): são 6 contêineres (cada peça
isolada na sua "caixa"; um deles só prepara o armazém e termina) que sobem na ordem certa.

**Para a turma — o que é um contêiner:** uma caixa fechada com um programa e tudo que ele
precisa para rodar, igual em qualquer computador. É o que evita o "na minha máquina funciona".

---

## 5. Tecnologias (slide 9)

| Camada | Tecnologias | Por que essa escolha (simples) |
|---|---|---|
| **Tela** | React, TypeScript, Vite, Tailwind CSS, Framer Motion | Interface moderna e fácil de manter; TypeScript evita erros de digitação de dados |
| **API central** | Go | Rápido, leve e ótimo para atender muitos pedidos ao mesmo tempo |
| **Inteligência artificial** | Python, PyTorch | Linguagem padrão da IA: as melhores bibliotecas de áudio e de aprendizado de máquina estão nela |
| **Fila e estado** | Redis | Simples e muito rápido; serve como caixa de pedidos entre os serviços |
| **Arquivos** | MinIO (compatível com o armazenamento da Amazon S3) | Armazém de arquivos que funciona igual ao da nuvem, mas roda local |
| **Separar instrumentos** | Modelos de IA (Roformer, Demucs) rodando no Modal.com | Separação precisa de GPU potente |
| **Transcrever notas** | Modelo da ByteDance (piano), torchcrepe (voz), Basic Pitch (guitarra e outros) | Cada modelo é bom em um tipo de som |
| **Áudio e MIDI** | ffmpeg, librosa, pretty_midi | Converter formatos, analisar o som, escrever o arquivo MIDI |
| **Infraestrutura** | Docker e Docker Compose | Sobe tudo com um comando, igual em qualquer máquina |
| **Código** | Git e GitHub (6 repositórios) | Um repositório por peça |

**Três linguagens no projeto:** Go (API), Python (IA) e TypeScript (tela). Cada uma onde é mais forte.

**IA, sem assustar:** são modelos já treinados por pesquisadores (alguns são open-source).
O nosso trabalho foi **integrá-los num sistema que funciona de ponta a ponta**, escolher o
modelo certo para cada caso e tratar o resultado (limpar notas erradas, ajustar volume).

---

## 6. Decisões de arquitetura (slide 10)

Escolha 3 e explique com calma.

**1. Um "gerente" que conhece a ordem (orquestração).**
Os serviços de separação e de transcrição **não sabem que o outro existe**. Cada um faz sua
parte e avisa a API central; é ela que manda o pedido para a próxima etapa.
*Vantagem:* para trocar ou acrescentar uma etapa (por exemplo, uma etapa de "legendar"),
mexemos em um lugar só.

**2. Fila de pedidos em vez de ligação direta.**
A API deixa o pedido numa fila e continua atendendo outros usuários; o trabalhador pega
quando está livre. Se um serviço cair, **o pedido fica esperando na fila**, não se perde.
*Analogia:* a comanda fica pendurada até alguém da cozinha pegar.

**3. Mensagens leves, arquivos pesados no armazém.**
A fila só carrega "recados" pequenos ("o arquivo está em tal lugar"). O áudio em si fica no
armazém compartilhado. Assim a fila continua rápida e os serviços não precisam dividir disco.

**4. A parte pesada fica fora do notebook.**
A separação de instrumentos precisa de placa de vídeo potente, então roda numa GPU na nuvem.
O resto roda local. Pagamos GPU só pelo que usamos.

**5. Mesma base, hardware diferente.**
O sistema roda com a placa de vídeo do notebook **ou** só com o processador, trocando um
arquivo de configuração. Ou seja, funciona em máquinas sem placa dedicada (mais devagar).

**6. Presets em vez de configuração técnica.**
O usuário escolhe "piano" ou "voz". Por trás, cada escolha aciona o modelo de IA mais
adequado. Ele não precisa saber o que é um modelo.

---

## 7. Desafios que enfrentamos (slide 11)

Mostram o trabalho real do grupo. Escolha 3 ou 4.

| Desafio | O que aconteceu | Como resolvemos |
|---|---|---|
| **Memória acabando** | Uma etapa de limpeza do áudio estourava os ~3,7 GB de memória disponíveis ao processar a música inteira | Passamos a processar a música **em pedaços de 20 segundos**; o uso ficou em ~1 GB |
| **Dependência gigante** | A biblioteca de separação trazia ~2 GB de ferramentas de IA que a gente nem usava | Copiamos só a parte que conversa com a nuvem (um cliente pequeno) |
| **Ferramenta que sumiu** | As imagens oficiais do armazém (MinIO) saíram do Docker Hub e o build quebrou | Trocamos por uma versão mantida pela comunidade |
| **Placa de vídeo no Docker** | A GPU funcionava no Windows mas o contêiner não a enxergava | Descobrimos que faltava pedir a GPU na configuração e criamos um modo para ela |
| **Tempo de build** | A imagem com suporte a GPU tem ~9 GB e leva ~35 min para construir | Criamos uma versão só-CPU de ~3 GB para desenvolver rápido |
| **Tela travando** | O navegador travava ao falar com a API (problema de rede do Docker no Windows) | Ajustamos como as portas são publicadas |
| **Mudar sem quebrar** | Passamos de "um MIDI" para "um MIDI por instrumento" com o frontend já em uso | Mantivemos o formato antigo funcionando junto com o novo |

**Mensagem para o professor:** "Cada problema acima apareceu rodando o sistema de verdade, não
estava no tutorial."

---

## 8. Números reais e demonstração

### Um teste real que fizemos
- Música de **3 min 49 s** (MP3 de 5,3 MB), preset **piano**
- Resultado: **1.618 notas**, andamento ~**136 BPM**, tom **Sol menor**
- Tempo total: **~8 min** na placa de vídeo do notebook (RTX 3050)
  - separação na nuvem: ~4,7 min
  - transcrição na GPU local: ~3,4 min (a inferência em si leva ~1,3 min)
- Só com processador, o tempo variou de **~8 a ~20 min** nas nossas medições (depende da execução e da música)

> **Atenção ao falar de BPM e tom:** são **estimativas automáticas**. Na mesma música o
> sistema já chegou em 90 e em 136 BPM (razão de 3 para 2). Diga "andamento estimado".

### Em números
- **6 repositórios**, **6 contêineres** (5 serviços permanentes + 1 de preparação), **3 linguagens**
- **6 presets** previstos (5 oferecidos na tela; bateria ainda indisponível, ver seção 9)
- Limite de envio: **MP3 ou WAV de até ~30 MB** (WAV sem compressão passa disso com cerca de 3 minutos)
- A tela consulta o andamento a cada **~7 segundos**
- Testes automatizados na API (Go) e no separador (Python)

### Roteiro de demonstração (sem esperar o processamento)
O frontend já tem **3 transcrições reais fixas no Histórico**, justamente para isso:

1. Abra **Histórico** e mostre as entradas (cada uma com data e hora de quando foi feita)
2. Clique em uma → tela de **resultado** (andamento, tom, número de notas)
3. **Abrir player**: as notas aparecem sobre um teclado e tocam com **som sintetizado simples**
   (não é um piano real; avise a turma para não esperar timbre de piano e **teste o volume antes**)
4. **Baixar MIDI** e (opcional) abra o arquivo em um programa de música
5. Mostre `docker compose ps` no terminal: os serviços rodando (o `minio-init` aparece como "Exited"; é normal, ele só cria o armazém e termina)

Se der tempo e a internet ajudar, envie um áudio curto **só para mostrar o início do fluxo**
(o status muda para "processando"), explicando que o resto leva alguns minutos.

---

## 9. Limitações e próximos passos (slide 12)

Falar disso com franqueza passa maturidade.

### O que ainda não existe ou não foi validado
- **Login e cadastro**: as telas existem, mas o servidor ainda responde "não implementado".
  Hoje qualquer pessoa usa o sistema e o histórico fica só no navegador.
- **Bateria**: o preset existe, mas não funciona. Não achamos modelo de bateria que seja
  instalável **e** tenha licença que permita uso comercial.
- **Só o preset de piano foi testado de ponta a ponta** com música de verdade. Voz, guitarra e
  instrumental estão implementados, mas marcados como **experimentais**.
- **Qualidade musical não é medida por número**: avaliamos ouvindo. Não existe uma nota
  objetiva de "transcrição boa".
- **Não prometer partitura perfeita:** a IA erra notas, principalmente em músicas densas.

### Riscos técnicos que conhecemos
- **Falha ocasional da placa de vídeo**: aconteceu 1 vez em 3 execuções com a GPU; ao reenviar,
  funcionou. A causa não foi identificada.
- **O MinIO (armazém) foi arquivado pelos autores em 2026**: funciona, mas não recebe mais
  atualizações. A troca por outro armazém é um próximo passo previsto.
- **Sem proteção de acesso** e sem limite de uso por pessoa.

### Próximos passos
- Login (inclusive com Google) e histórico por usuário
- Lista de transcrições guardada no servidor
- Avisar o andamento em tempo real, em vez de a tela perguntar a cada 7 s
- Colocar o sistema na nuvem (hoje roda no notebook)
- Trocar o armazém de arquivos por uma alternativa mantida
- Mais testes automatizados (especialmente no frontend)

---

## 10. Perguntas que podem fazer (e respostas prontas)

**"Isso não existe pronto por aí?"**
Existem ferramentas de separação e de transcrição isoladas. O diferencial do projeto é
**juntar as duas etapas num fluxo único**, com escolha simples para o usuário, e a arquitetura
que permite trocar qualquer peça.

**"Vocês treinaram a inteligência artificial?"**
Não. Usamos **modelos já treinados**, de pesquisadores e empresas. Nosso trabalho foi
integrá-los, escolher o modelo certo para cada tipo de som e tratar o resultado.

**"Por que tantos serviços para um projeto desse tamanho?"**
Porque as partes têm **necessidades muito diferentes**: a API precisa atender muita gente
rápido (Go), a IA precisa das bibliotecas do Python e de GPU, e o armazenamento é outra
preocupação. Separar deixa cada uma evoluir e falhar sem derrubar as outras.
Reconheça: para um sistema pequeno, um programa só seria mais simples; escolhemos
microsserviços também para **aprender e mostrar** a arquitetura.

**"E se um serviço cair?"**
O pedido fica esperando na fila e é processado quando o serviço volta. Isso já aconteceu
nos testes. O ponto fraco é que **um pedido interrompido no meio pode ficar "travado"** sem
aviso: temos um exemplo disso nos testes e é uma melhoria prevista.

**"Por que demora tanto?"**
A separação de instrumentos é cara computacionalmente (rodamos numa GPU em nuvem) e a
transcrição também. Em hardware mais forte, o tempo cai.

**"Os dados dos usuários estão seguros?"**
Ainda não: não há login nem controle de acesso. É uma limitação declarada do estágio atual.

**"Quanto custa rodar?"**
A parte local não tem custo. A separação usa GPU em nuvem (Modal) e é cobrada por uso.

**"Dá para usar com qualquer música?"**
Funciona melhor com músicas em que o instrumento aparece com clareza. Músicas muito densas
ou com muito efeito reduzem a precisão.

---

## 11. Glossário (para a turma)

| Termo | Explicação curta |
|---|---|
| **MIDI** | Arquivo com instruções musicais (quais notas, quando e com que força), não é som gravado |
| **Stem / trilha** | Um instrumento isolado da mistura (a voz sozinha, o piano sozinho) |
| **Separação de fontes** | IA que "desmistura" uma música em instrumentos |
| **Transcrição** | IA que ouve um instrumento e escreve as notas |
| **Microsserviço** | Programa pequeno com uma função só, que conversa com outros |
| **Orquestrador** | Quem coordena a ordem das etapas (a nossa API central) |
| **Fila** | Lista de tarefas pendentes que os serviços consomem |
| **API** | Porta de entrada pela qual a tela conversa com o servidor |
| **Contêiner (Docker)** | Caixa fechada com um programa e tudo que ele precisa |
| **GPU** | Placa de vídeo, ótima para os cálculos pesados da IA |
| **Preset** | Opção pronta escolhida pelo usuário (ex.: "piano") |
| **Polling** | A tela perguntar de tempos em tempos "já terminou?" |
| **Modelo de IA** | Programa treinado com muitos exemplos para reconhecer padrões |

---

## 12. Onde está o código

Organização no GitHub: **Projeto-Integrador-VibeNote**

| Repositório | Conteúdo |
|---|---|
| `frontend` | A tela (React) |
| `core-api` | API central / orquestrador (Go) |
| `Stem-Sep-Service` | Separador de instrumentos (Python) |
| `transcribe-service` | Transcritor de notas (Python + IA) |
| `infra` | Configuração para subir tudo junto (Docker Compose) |
| `Docs` | Documentação (arquitetura, contrato da API, este material) |

---

## 13. Dicas para montar os slides

- **Um diagrama por ideia.** O slide 5 (arquitetura) merece tela cheia.
- **Poucas palavras por slide**; o texto da coluna "Fala" é para você dizer, não para projetar.
- **Mostre o produto funcionando** (slide 4 e a demonstração) antes de explicar a arquitetura.
- Se a turma for de áreas diferentes, **comece pela analogia do restaurante** e só depois
  mostre os nomes técnicos.
- Evite listar todas as tecnologias de uma vez: use a tabela da seção 5 como **apêndice**.
- Tenha o **vídeo gravado** do fluxo completo como plano B, caso a demonstração falhe.
