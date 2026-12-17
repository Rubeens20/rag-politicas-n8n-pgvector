# Asistente de políticas con RAG · n8n + pgvector + Ollama

Chatbot de atención al cliente que responde dudas sobre las políticas de una tienda (devoluciones, cambios y cancelaciones, pagos y reclamaciones) **usando solo sus documentos oficiales** y citando de qué documento sale cada respuesta.

> 🇬🇧 **In short:** a Retrieval-Augmented Generation (RAG) customer-service chatbot built with n8n. An ingestion workflow loads Word policies from Google Drive, splits them into chunks, embeds them locally with Ollama (`embeddinggemma`, 768 dims) and stores them in PostgreSQL + pgvector. A query workflow exposes a web chat where an AI agent (Claude Haiku 4.5 via OpenRouter) searches the vector store as a tool, keeps conversation memory and answers citing the source document. Everything runs on Docker.

Proyecto de formación en Big Data e IA, con un cliente ficticio: **Ferrobrújula Suministros**, una ferretería con tienda online.

![Chat respondiendo una consulta con dos políticas](docs/img/chat-consulta-mixta.jpg)

## Qué hace

- **Ingesta:** lee los documentos Word de una carpeta de Google Drive, los divide en fragmentos, genera los embeddings en local y los guarda en PostgreSQL con pgvector.
- **Consulta:** un chat web público (Hosted Chat de n8n) con un agente de IA que decide cuándo buscar en las políticas, recuerda la conversación y cita el documento de origen.
- Si algo no está en las políticas, lo dice en vez de inventárselo.

## Arquitectura

```mermaid
flowchart LR
    subgraph Ingesta
        GD[Google Drive<br/>políticas .docx] --> DL[Descarga y<br/>extracción de texto]
        DL --> SP[Fragmentos<br/>600 car. / 100 solape]
        SP --> EM1[Ollama<br/>embeddinggemma]
        EM1 --> PG[(PostgreSQL<br/>+ pgvector)]
    end
    subgraph Consulta
        U[Cliente] --> CH[Hosted Chat n8n]
        CH --> AG[Agente IA<br/>Claude Haiku 4.5]
        AG <--> MEM[Memoria<br/>10 turnos]
        AG <--> T[Herramienta<br/>buscar_politicas]
        T --> EM2[Ollama<br/>embeddinggemma]
        EM2 --> PG
    end
```

## Tecnologías

| Pieza | Uso |
|---|---|
| **n8n 2.46** | Orquestación de los dos workflows y agente de IA |
| **PostgreSQL 18 + pgvector 0.8** | Almacén de vectores (búsqueda por similitud) |
| **Ollama · embeddinggemma** | Embeddings en local, 768 dimensiones |
| **OpenRouter · Claude Haiku 4.5** | Modelo de chat del agente (temperatura 0,1) |
| **Google Drive** | Origen de los documentos |
| **Docker Compose** | Todo el entorno en contenedores sobre una red compartida |

## Workflows

### 1. Ingesta de políticas

![Workflow de ingesta](docs/img/workflow-ingesta.jpg)

1. Busca la carpeta `ecommerce` en Google Drive, lista los Word y los descarga.
2. Vacía la carga anterior para que repetir la ingesta no duplique datos.
3. Extrae el texto y añade metadatos: `nombre_documento`, `gdrive_id` y `fecha_carga`.
4. Divide en fragmentos de **600 caracteres con 100 de solape**. Empecé con 1000/200, pero los fragmentos mezclaban varias condiciones y la búsqueda era menos precisa.
5. Genera los embeddings con `embeddinggemma` y los inserta en la tabla `wf02_politicas_ferrobrujula_vectores`.
6. Cuenta los fragmentos de cada documento como comprobación final.

Resultado: **73 fragmentos** de 4 documentos, todos con vectores de 768 dimensiones.

![Comprobación en DBeaver](docs/img/pgvector-dbeaver.jpg)

### 2. Consulta con agente

![Workflow de consulta](docs/img/workflow-consulta.jpg)

- **Agente de IA** con un System Message que fija las reglas: tratar de usted, buscar una vez por cada cosa que se pregunta, aplicar las excepciones de cada norma y citar cada documento junto a la parte que respalda.
- **Herramienta `buscar_politicas`:** pgvector en modo *retrieve-as-tool*, recupera los **15 fragmentos** más parecidos con su metadato de origen.
- **Memoria** de los últimos 10 intercambios de cada sesión, para entender preguntas de seguimiento.
- **Mismo modelo de embeddings** que en la ingesta; si no, los vectores no serían comparables.

## Pruebas

Se validó con 8 pruebas de aceptación, todas superadas:

| Prueba | Qué se comprueba | ¿Busca en pgvector? |
|---|---|---|
| Saludo | Responde sin usar herramientas | No |
| Plazo de devolución | 30 días naturales desde la recepción | Sí |
| Corrección de dirección | Cómo pedirlo y cómo saber que se aplicó | Sí |
| Dos cargos del mismo importe | Distingue autorización y cargo | Sí |
| Primera respuesta a una reclamación | 2 días hábiles | Sí |
| Consulta mixta | Responde con dos políticas y cita las dos | Sí, 2 búsquedas |
| Memoria | Pregunta de seguimiento en la misma sesión | Solo en el primer turno |
| Dato inexistente | Dice que no figura en las políticas | Sí |

<p float="left">
  <img src="docs/img/chat-cambio-direccion.jpg" width="49%" />
  <img src="docs/img/chat-memoria.jpg" width="49%" />
</p>

## Problemas que resolví

- **El modelo local se equivocaba con las excepciones.** Con `qwen2.5:7b` en Ollama los fragmentos recuperados eran correctos, pero tardaba ~1 minuto y a veces invertía una excepción. Probé `gpt-4.1-mini` (agrupaba las fuentes al final) y me quedé con **Claude Haiku 4.5**, que pasó las 8 pruebas en pocos segundos.
- **Un dato no aparecía entre los fragmentos.** Para la pregunta de plazos de reclamación, el fragmento correcto no se recuperaba. Lo solucioné reduciendo el tamaño de los fragmentos, subiendo de 6 a 15 los recuperados y pidiendo al agente que busque con las palabras del cliente.
- **Embeddings en local, chat en la nube:** los documentos se vectorizan sin salir del equipo. Solo las preguntas van a OpenRouter, que tiene coste por uso.

## Cómo ejecutarlo

```bash
docker network create ai_network
cp .env.example .env          # pon tu contraseña de PostgreSQL
docker compose up -d
docker exec ollama ollama pull embeddinggemma
```

1. Abre http://localhost:5678 y crea tu usuario de n8n.
2. Importa los dos JSON de [`workflows/`](workflows/).
3. Crea las credenciales en n8n: **Postgres** (host `postgres-vector`, puerto 5432, SSL desactivado), **Ollama** (`http://ollama:11434`), **OpenRouter** y **Google Drive**.
4. Sube tus documentos Word a una carpeta de Drive llamada `ecommerce` y ejecuta la ingesta.
5. Activa el workflow de consulta y abre la URL de su chat.

Los documentos de políticas originales no se incluyen porque son material del curso; puedes usar cualquier conjunto de documentos propios.

## Estructura

```
├── docker-compose.yml      n8n + pgvector + Ollama
├── .env.example            variables sin valores reales
├── sql/                    extensión vector y consulta de comprobación
├── workflows/              workflows de n8n exportados (sin credenciales)
└── docs/img/               capturas
```

---

Autor: **Rubén Basilio** · [GitHub](https://github.com/Rubeens20)
