FROM python:3.12-slim
WORKDIR /app
COPY server.py .
ENV SHARES_DIR=/data
VOLUME ["/data"]
EXPOSE 8086
CMD ["python", "server.py"]
