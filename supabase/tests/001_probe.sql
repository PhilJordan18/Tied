begin;
select plan(2);
select ok(true, 'the database answers');
select is(1 + 1, 2, 'the sum is right');
select * from finish();
rollback;
