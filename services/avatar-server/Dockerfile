FROM python:3.12-slim
WORKDIR /app
COPY server.py .
ENV AVATAR_DIR=/data
VOLUME ["/data"]
EXPOSE 8085
CMD ["python", "server.py"]
