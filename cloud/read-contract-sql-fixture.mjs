import {DatabaseSync} from 'node:sqlite';

// Test-only SQL reference, copied from the original TaskRepo read contracts.
// It selects existing row identities; it never normalizes or hydrates payloads.
// This is not compiled Swift validation, and it imports no product comparator.
export function originalReadRows(rows,{kind='listTasks',listId,today}={}){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(id TEXT PRIMARY KEY,list_id TEXT,status TEXT,priority INTEGER,'+
      'due_date TEXT,planned_date TEXT,available_from TEXT,archived_at TEXT,'+
      'priority_effective INTEGER GENERATED ALWAYS AS (COALESCE(priority,4)) VIRTUAL)');
    const insert=db.prepare('INSERT INTO tasks(id,list_id,status,priority,due_date,planned_date,'+
      'available_from,archived_at) VALUES(?,?,?,?,?,?,?,?)');
    const byID=new Map();
    for(const row of rows){
      insert.run(row.id,row.list_id??null,row.status??null,row.priority??null,row.due_date??null,
        row.planned_date??null,row.available_from??null,row.archived_at??null);
      byID.set(row.id,row);
    }
    const listOrder='NULLIF(priority_effective, 4) ASC NULLS LAST, due_date ASC NULLS LAST, id ASC';
    let sql,bindings=[];
    if(kind==='listTasks'){
      sql='SELECT id FROM tasks WHERE tasks.archived_at IS NULL ORDER BY '+listOrder;
    }else if(kind==='listDetail'){
      sql="SELECT id FROM tasks WHERE tasks.archived_at IS NULL AND status IN ('open', 'in_progress')"+
        ' AND list_id = ? ORDER BY '+listOrder;
      bindings=[listId];
    }else if(kind==='todayPool'){
      // TaskReadBuckets predicates and TaskRepo.Read.getTodayPoolTasks.
      const overdue='tasks.due_date < :today';
      const pool='(COALESCE(tasks.planned_date, tasks.due_date) <= :today'+
        ' AND (tasks.due_date IS NULL OR tasks.due_date >= :today))';
      const visible='(tasks.available_from IS NULL OR tasks.available_from <= :today'+
        ' OR (tasks.due_date IS NOT NULL AND tasks.due_date < :today))';
      sql="SELECT id FROM tasks WHERE status IN ('open', 'in_progress') AND tasks.archived_at IS NULL"+
        ' AND ('+overdue+' OR ('+pool+' AND '+visible+") OR tasks.status = 'in_progress')"+
        " ORDER BY tasks.status = 'in_progress' DESC, priority_effective ASC, due_date ASC NULLS LAST, id ASC";
      bindings=[{':today':today}];
    }else throw new Error('Unknown original read reference');
    return db.prepare(sql).all(...bindings).map(row=>byID.get(row.id));
  }finally{db.close();}
}


// Test-only counts are the original CoreService.listCounts / ListRepo SQL.
// These queries describe supplied current cloud rows; they do not decode or
// assert native acceptance of opaque/future sync records.
export function originalListCounts(rows,listId){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(list_id TEXT,status TEXT,archived_at TEXT)');
    const insert=db.prepare('INSERT INTO tasks(list_id,status,archived_at) VALUES(?,?,?)');
    for(const row of rows)insert.run(row.list_id??null,row.status??null,row.archived_at??null);
    const count=(sql)=>db.prepare(sql).get(listId).n;
    return {
      openCount:count("SELECT COUNT(*) AS n FROM tasks WHERE list_id = ? AND status IN ('open', 'in_progress') AND archived_at IS NULL"),
      completedCount:count("SELECT COUNT(*) AS n FROM tasks WHERE list_id = ? AND status = 'completed' AND archived_at IS NULL"),
      totalCount:count('SELECT COUNT(*) AS n FROM tasks WHERE list_id = ? AND archived_at IS NULL')
    };
  }finally{db.close();}
}

// Test-only reference from ListRepo.getListsWithCountsPage's active catalog.
// Valid input rows retain the original raw TEXT ordering; no date conversion,
// product comparator, native decoder, or implicit historical position is used.
export function originalListCatalog(rows){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE lists(id TEXT PRIMARY KEY,position INTEGER NOT NULL,'+
      'created_at TEXT NOT NULL,archived_at TEXT)');
    const insert=db.prepare('INSERT INTO lists(id,position,created_at,archived_at) VALUES(?,?,?,?)');
    const byID=new Map();
    for(const row of rows){
      insert.run(row.id,row.position,row.created_at,row.archived_at??null);
      byID.set(row.id,row);
    }
    return db.prepare('SELECT id FROM lists WHERE archived_at IS NULL '+
      'ORDER BY position ASC, created_at ASC, id ASC').all().map(row=>byID.get(row.id));
  }finally{db.close();}
}
