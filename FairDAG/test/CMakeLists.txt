include_directories(../src/
                    ../salticidae/include/
                    ../)

add_executable(test_secp256k1 test_secp256k1.cpp)
target_link_libraries(test_secp256k1 hotstuff_static)

add_executable(test_dag_augmented_fairdag_hs
    test_dag_augmented_fairdag_hs.cpp
    ../src/dag_augmented_fairdag_hs.cpp)
target_include_directories(test_dag_augmented_fairdag_hs PRIVATE
    ../src/ ../include/)

# FairDAG-RL: test_graph removed (CondensationGraph no longer used)
# add_executable(test_graph test_graph.cpp)
# target_link_libraries(test_graph hotstuff_static)
