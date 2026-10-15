#!/bin/sh
set -e

echo "Running Prisma db push..."
npx prisma db push

echo "Starting order-service..."
npm start
