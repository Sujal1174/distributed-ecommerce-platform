#!/bin/sh
set -e

echo "Running Prisma db push..."
npx prisma db push

echo "Starting product-service..."
npm start
