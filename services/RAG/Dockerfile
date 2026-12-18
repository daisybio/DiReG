FROM python:3.10-slim

WORKDIR /app

# Install system dependencies
RUN apt-get update && apt-get install -y \
    build-essential \
    && rm -rf /var/lib/apt/lists/*

# Install Python dependencies, resolved as they were when the Chroma DB was
# built (May 2025). rag_pipeline_for_r.py uses the LangChain 0.3 API
# (langchain.prompts, langchain.chains), which was removed in LangChain 1.x.
RUN pip install --no-cache-dir uv \
    && uv pip install --system --no-cache --exclude-newer 2025-05-18T00:00:00Z \
       fastapi \
       uvicorn \
       "langchain>=0.3,<0.4" \
       "langchain-openai>=0.3,<0.4" \
       "langchain-chroma>=0.2,<0.3" \
       chromadb \
       pydantic

    
# Copy the Chroma database directly into the container
# This assumes the openai_chroma_db directory exists in the build context
COPY chromadb_w_openaiembedding_semantic_chuncking /app/chromadb_w_openaiembedding_semantic_chuncking    

# Copy application files
COPY rag_pipeline_for_r.py /app/
COPY rag_pipeline_api.py /app/


# Expose the port the app runs on
EXPOSE 8008

# Command to run the application
CMD ["uvicorn", "rag_pipeline_api:app", "--host", "0.0.0.0", "--port", "8008"]