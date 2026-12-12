import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { DatabaseSync } from 'node:sqlite';
import { createDatabase } from '../src/db.js';
import { ProductRepository } from '../src/repositories.js';
import type { ProductInput } from '../src/types.js';

const input: ProductInput = {
  name: '红富士苹果',
  category: '水果',
  description: '当季新鲜苹果',
  sellingPoints: ['清脆', '多汁'],
  price: 29.9,
  serviceArea: '上海市',
  disclaimers: ['实际规格以页面为准'],
  enabled: true,
};

describe('ProductRepository', () => {
  let db: DatabaseSync;
  let repository: ProductRepository;

  beforeEach(() => {
    db = createDatabase(':memory:');
    repository = new ProductRepository(db);
  });

  afterEach(() => db.close());

  it('创建、读取、更新并删除产品', () => {
    const created = repository.create(input);
    expect(created.id).toBeTypeOf('string');
    expect(created.sellingPoints).toEqual(['清脆', '多汁']);
    expect(created.createdAt).toBe(created.updatedAt);
    expect(Number.isSafeInteger(created.createdAt)).toBe(true);
    expect(Number.isSafeInteger(created.updatedAt)).toBe(true);
    expect(repository.getById(created.id)).toEqual(created);
    expect(repository.list()).toHaveLength(1);

    const updated = repository.update(created.id, {
      name: '精选红富士',
      sellingPoints: ['清甜'],
      enabled: false,
    });
    expect(updated).toMatchObject({
      id: created.id,
      name: '精选红富士',
      category: '水果',
      sellingPoints: ['清甜'],
      enabled: false,
    });
    expect(updated?.createdAt).toBe(created.createdAt);
    expect(Number.isSafeInteger(updated?.updatedAt)).toBe(true);

    expect(repository.delete(created.id)).toBe(true);
    expect(repository.getById(created.id)).toBeNull();
    expect(repository.delete(created.id)).toBe(false);
  });

  it('只返回启用产品', () => {
    repository.create(input);
    repository.create({ ...input, name: '停用产品', enabled: false });
    expect(repository.listEnabled().map((product) => product.name)).toEqual(['红富士苹果']);
  });

  it('新库使用 INTEGER 存储全部 Unix 毫秒时间戳', () => {
    for (const [table, columns] of [
      ['products', ['created_at', 'updated_at']],
      ['comments', ['timestamp']],
      ['reply_logs', ['created_at']],
    ] as const) {
      const rows = db.prepare(`PRAGMA table_info(${table})`).all() as unknown as Array<{ name: string; type: string }>;
      for (const column of columns) {
        expect(rows.find((row) => row.name === column)?.type).toBe('INTEGER');
      }
    }
  });
});
