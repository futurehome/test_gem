# GEM's AIG standard-cell library -> DC db
read_lib /home/eda/proj/test_gem/GEM/aigpdk/aigpdk.lib
write_lib aigpdk -format db -output /home/eda/proj/test_gem/dc/aigpdk.db
puts "LIB2DB_DONE"
exit
