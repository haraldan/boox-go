echo == esc; content update --uri content://com.onyx.content.database.ContentProvider/Metadata --bind 'extraAttributes:s:a\:b' --where 'id=-1' 2>&1 | head -1
echo == done