# aspnet:9.0 + OpenMP runtime: ML.NET (MKL / SSA forecasting) loads libiomp5.so at runtime.
# Built and pushed to the ACR by deploy-azure.yml; tag = hash of this file.
FROM mcr.microsoft.com/dotnet/aspnet:9.0
USER root
RUN apt-get update -qq \
 && apt-get install -y --no-install-recommends libomp5-14 \
 && ln -s "$(ls /usr/lib/llvm-14/lib/libomp.so.5)" /usr/lib/x86_64-linux-gnu/libiomp5.so \
 && rm -rf /var/lib/apt/lists/*
