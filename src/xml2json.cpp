#include <boost/property_tree/xml_parser.hpp>
#include <boost/algorithm/string.hpp>
#include <boost/json/serialize.hpp>

#include <exception>
#include <fstream>
#include <iostream>
#include <string_view>

#include "helpers.h"
#include "xml2json.h"

void clean_test_case_output(std::string& text)
{
    boost::replace_all(text, "#if defined(EXERCISM_RUN_ALL_TESTS)", "");
    boost::replace_all(text, "#endif", "");
    rtrim(text);
}

std::string restrict_msg_length(std::string uncut_msg) {
    // the database limits messages to 65536 characters, lets err on the safe side and cut at 65k
    int limit{65'000};
    if (uncut_msg.length() > limit) {
        return uncut_msg.substr(0, limit) + "... (Output was truncated.)";
    }
    return uncut_msg;
}

void Output_message::load_from_catch2_xml(const std::string &xml_test_output_file, const std::string &compilation_error_file)
{
    // The test executable writes the XML file. If there is no file, the
    // executable wasn't built, so the compiler's output is the message.
    std::ifstream xml_file(xml_test_output_file);
    if (!xml_file)
    {
        status = "error";
        message = restrict_msg_length(read_file(compilation_error_file));
        return;
    }

    // Create an empty property tree object
    pt::ptree tree;

    // Catch2 finishes the XML file even when a test crashes, because it catches
    // the signal. If the file stops part way, the tests ended without Catch2,
    // for example because the code called exit(), or because it crashed in the
    // browser runner, where Catch2 can't catch signals.
    try
    {
        pt::read_xml(xml_file, tree);
    }
    catch (const pt::xml_parser_error &)
    {
        status = "error";
        message = "The tests stopped before they finished, so there are no test results. "
                  "This can happen if the code calls exit() or crashes.";
        return;
    }

    try
    {
        // Check if all test have succeded
        int failures = tree.get<int>("Catch2TestRun.OverallResultsCases.<xmlattr>.failures");
        if (failures == 0)
        {
            status = "pass";
        }
        else
        {
            status = "fail";
        }

        for (const auto &test_case : tree.get_child("Catch2TestRun"))
        {
            if (test_case.first != "TestCase")
                continue;

            std::string name{test_case.second.get<std::string>("<xmlattr>.name")};
            std::string status{"pass"};
            std::string message{""};
            if (!test_case.second.get<bool>("OverallResult.<xmlattr>.success"))
            {
                status = "fail";
                message = restrict_msg_length(build_test_message(test_case.second));
            }

            int task_id{0};
            try
            {
                std::string tags{test_case.second.get<std::string>("<xmlattr>.tags")};
                size_t found = tags.find("task_");
                if (found != std::string::npos)
                {
                    task_id = tags[found + 5] - '0';
                    // check if it is a double-digit number:
                    char possible_second_digit{tags[found + 6]};
                    if (possible_second_digit >= '0' && possible_second_digit <= '9')
                    {
                        task_id *= 10;
                        task_id += possible_second_digit - '0';
                    }
                }
            }
            catch (...)
            {
            }

            std::string output{""};
            try
            {
                output = test_case.second.get<std::string>("OverallResult.StdOut");
                // The output text, cannot exceed 500 characters:
                const int character_limit{500};
                if (output.length() > character_limit)
                {
                    output.resize(449);
                    output += "\nOutput was truncated. Please limit to 500 chars";
                }
            }
            catch (...)
            {
            }

            Test_result result{
                name,
                status,
                message,
                output,
                "", // Test Code is generated from another function that can be called with the test_case_file
                task_id};
            tests.emplace_back(result);
        }
    }
    catch (std::exception &e)
    {
        // The XML has a shape this parser doesn't know.
        status = "error";
        message = std::string{"The test runner could not read the test results: "} + e.what();
    }
}

std::string to_json_pair(const std::string &name, const std::string &value, bool first_item = false)
{
    if (value != "")
    {
        return (first_item ? "\"" : ", \"") + name + "\": " + boost::json::serialize(value);
    }
    return "";
}

std::string to_json_pair(const std::string &name, int value, bool first_item = false)
{
    if (value != 0)
    {
        return (first_item ? "\"" : ", \"") + name + "\": " + std::to_string(value);
    }
    return "";
}

void Output_message::save_as_exercism_json(const std::string &filename)
{
    // Boost's JSON export from ptree can only write strings, not pure int as values.
    // Thus, this is the manal way:
    std::ofstream json_file(filename);
    if (json_file.is_open())
    {
        // Write basics
        json_file << "{"
                  << to_json_pair("version", version, true)
                  << to_json_pair("status", status);
        if (status != "pass")
        {
            json_file << to_json_pair("message", message);
        }

        // Write test results:
        if (status != "error")
        {
            json_file << ", "
                      << "\"tests\": [";
            std::size_t test_counter{};
            for (const auto &result : tests)
            {
                result.add_result_to_json(json_file);
                if (tests.size() > ++test_counter)
                    json_file << ", ";
            }
            json_file << "]";
        }
        json_file << "}";
        json_file.close();
    }
}

// The "file:line" of a Catch2 XML element, followed by a newline.
static std::string location(const pt::ptree &element)
{
    return element.get<std::string>("<xmlattr>.filename") + ":" + element.get<std::string>("<xmlattr>.line") + "\n";
}

std::string Output_message::build_test_message(const pt::ptree &tree)
{
    // V2 template:
    // \nFAILED:\n  REQUIRE( leap::is_leap_year(2000) )\nwith expansion:\n  false\nat /tmp/example-partial-fail/example_partial_fail_test.cpp:31\n
    // A crash (such as a segmentation fault) ends the test, so report it first.
    if (const auto fatal = tree.get_child_optional("FatalErrorCondition"))
    {
        return "\nFAILED:\n  due to a fatal error condition:\n  " + trim_copy(fatal->data()) +
               "\nat " + location(*fatal);
    }
    // An exception thrown outside an assertion.
    if (!tree.get_child_optional("Expression"))
    {
        const auto &exception = tree.get_child("Exception");
        return "\nFAILED:\n  due to unexpected exception with message:\n  " + trim_copy(exception.data()) +
               "\nat " + location(exception);
    }

    std::string testing_type{tree.get<std::string>("Expression.<xmlattr>.type")};
    std::string original{trim_copy(tree.get<std::string>("Expression.Original"))};
    std::string expanded{trim_copy(tree.get<std::string>("Expression.Expanded"))};
    std::string filename{tree.get<std::string>("Expression.<xmlattr>.filename")};
    std::string line{tree.get<std::string>("Expression.<xmlattr>.line")};

    return "\nFAILED:\n  " + testing_type + "( " + original + " )\nwith expansion:\n  " + expanded + "\nat " + filename + ":" + line + "\n";
}

void Output_message::generate_test_code_from_test_file(const std::string &test_file_path)
{
    const std::string file_content{read_file(test_file_path)};
    for (auto &test_case : tests)
    {
        // Scans from the test name to the first curly and goes to the next "TEST_CASE" backward. 
        // Will also call a clean function to remove some common fragments between test cases.
        size_t position_of_test_name = file_content.find(test_case.name);
        size_t position_of_first_curly = file_content.find('{', position_of_test_name);
        size_t position_of_next_test = file_content.find("TEST_CASE", position_of_test_name);
        std::string test_case_content{file_content.substr(position_of_first_curly, position_of_next_test - position_of_first_curly)};
        clean_test_case_output(test_case_content);
        test_case.test_code = test_case_content; 
    }
}

void Test_result::add_result_to_json(std::ofstream &json_file) const
{
    json_file << "{"
              << to_json_pair("name", name, true)
              << to_json_pair("status", status);
    if (status != "pass")
    {
        json_file << to_json_pair("message", message);
    }
    json_file << to_json_pair("output", output)
              << to_json_pair("test_code", test_code)
              << to_json_pair("task_id", task_id)
              << "}";
}
