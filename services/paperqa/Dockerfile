# Use a lightweight Python 3.11 image
FROM python:3.11-slim

# Set the working directory inside the container
WORKDIR /app

# Install system dependencies (if needed by PaperQA)
RUN apt-get update && apt-get install -y \
    build-essential \
    libpoppler-dev \
    && rm -rf /var/lib/apt/lists/*

# Resolve all Python dependencies as they were when the PaperQA index was built
# (May 2025). Newer paper-qa / fhlmi / litellm releases are incompatible with
# both paperqa_endpoint.py and the prebuilt index.
RUN pip install --no-cache-dir uv \
    && uv pip install --system --no-cache --exclude-newer 2025-05-18T00:00:00Z \
       fastapi uvicorn "paper-qa==5.20.0" pydantic


# Copy your FastAPI app code into the container
COPY paperqa_endpoint.py /app/paperqa_endpoint.py

# Copy the existing index folder
COPY all_free_pdfs_index /app/all_free_pdfs_index

# Expose port 8000
EXPOSE 5555

# Command to run your FastAPI app
CMD ["uvicorn", "paperqa_endpoint:app", "--host", "0.0.0.0", "--port", "5555"]
